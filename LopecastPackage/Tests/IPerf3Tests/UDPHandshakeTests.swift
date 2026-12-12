//
//  UDPHandshakeTests.swift
//  IPerf3Tests
//
//  Created by Premysl Vlcek on 12.12.2026.
//

import Clocks
import Foundation
@testable import IPerf3
import os
import Testing
import TestSupport

@Suite(.mainSerialExecutor, .timeLimit(.minutes(1))) struct UDPHandshakeTests {
    /// Sends counted; `answer` decides what the server says to each send, by its number from 1.
    static func connect(
        clock: TestClock<Duration>,
        sends: OSAllocatedUnfairLock<Int>,
        answer: @escaping @Sendable (Int) -> [Data]
    ) async throws {
        let inbox = DatagramInbox()
        try await UDPHandshake.connect(
            clock: clock,
            send: {
                let count = sends.withLock { sends in
                    sends += 1
                    return sends
                }
                answer(count).forEach(inbox.deliver)
            },
            receive: { try await inbox.next() }
        )
    }

    /// The first reply was lost: the second try's counts, and the wait cut short by the timeout doesn't take it.
    @Test func aLostReplyIsTriedAgain() async throws {
        let clock = TestClock()
        let sends = OSAllocatedUnfairLock(initialState: 0)

        async let connected: Void = Self.connect(clock: clock, sends: sends) { $0 == 2 ? [UDPHandshake.reply] : [] }
        await clock.advance(by: UDPHandshake.retryInterval)
        try await connected

        #expect(sends.withLock { $0 } == 2)
    }

    @Test func noReplyAfterEveryTryMeansUDPIsBlocked() async throws {
        let clock = TestClock()
        let sends = OSAllocatedUnfairLock(initialState: 0)

        async let connected: Void = Self.connect(clock: clock, sends: sends) { _ in [] }
        for _ in 0 ..< UDPHandshake.tries {
            await clock.advance(by: UDPHandshake.retryInterval)
        }
        let outcome: Result<Void, any Error>
        do {
            try await connected
            outcome = .success(())
        } catch {
            outcome = .failure(error)
        }

        #expect(throws: IPerf3Error.udpNoReply) {
            try outcome.get()
        }

        #expect(sends.withLock { $0 } == UDPHandshake.tries)
    }

    /// A download's first datagram can overtake the reply.
    @Test func otherDatagramsAreSkipped() async throws {
        let clock = TestClock()
        let sends = OSAllocatedUnfairLock(initialState: 0)

        try await Self.connect(clock: clock, sends: sends) { _ in [Data(count: 1400), UDPHandshake.reply] }

        #expect(sends.withLock { $0 } == 1)
    }
}
