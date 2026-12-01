//
//  ConnectRetryTests.swift
//  SpeedTestKitTests
//
//  Created by Premysl Vlcek on 01.12.2026.
//

import Clocks
import ConcurrencyExtras
import IPerf3
import Network
import Testing
import TestSupport

@testable import SpeedTestKit

@Suite(.mainSerialExecutor) struct ConnectRetryTests {
    let delay = Duration.milliseconds(250)

    /// The ways a port between two iperf3 tests turns a client away, as seen against iperf 3.22.1: refused, or
    /// accepted by the closing port and then reset or closed.
    @Test(arguments: [
        NWError.posix(.ECONNREFUSED),
        NWError.posix(.ECONNRESET),
        NWError.posix(.EPIPE),
        IPerf3Error.connectionClosed
    ] as [any Error & Sendable])
    func aClientTurnedAwayTriesAgainAfterTheDelay(error: any Error & Sendable) async throws {
        let clock = ImmediateClock()
        let start = clock.now
        let calls = LockIsolated(0)

        let result = try await ConnectRetry.run(attempts: 5, delay: delay, clock: clock) {
            let call = calls.withValue {
                $0 += 1
                return $0
            }
            if call < 3 {
                throw error
            }
            return call
        }

        #expect(result == 3)
        #expect(start.duration(to: clock.now) == delay * 2)
    }

    @Test func aServerThatKeepsTurningItAwayFailsAfterTheLastAttempt() async {
        let calls = LockIsolated(0)

        await #expect(throws: NWError.posix(.ECONNREFUSED)) {
            try await ConnectRetry.run(attempts: 5, delay: delay, clock: ImmediateClock()) { () async throws in
                calls.withValue { $0 += 1 }
                throw NWError.posix(.ECONNREFUSED)
            }
        }

        #expect(calls.value == 5)
    }

    /// Only a port between two tests clears up in a moment. A timeout won't, and a busy server is a different port's
    /// job (failover), not a retry's.
    @Test(arguments: [NWError.posix(.ETIMEDOUT), IPerf3Error.serverBusy] as [any Error & Sendable])
    func anyOtherErrorEndsItAtOnce(error: any Error & Sendable) async {
        let calls = LockIsolated(0)

        await #expect(throws: (any Error).self) {
            try await ConnectRetry.run(attempts: 5, delay: delay, clock: ImmediateClock()) { () async throws in
                calls.withValue { $0 += 1 }
                throw error
            }
        }

        #expect(calls.value == 1)
    }
}
