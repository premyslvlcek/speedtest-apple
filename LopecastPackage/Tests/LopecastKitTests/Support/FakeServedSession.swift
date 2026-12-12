//
//  FakeServedSession.swift
//  LopecastKitTests
//
//  Created by Premysl Vlcek on 11.12.2026.
//

import Clocks
import ConcurrencyExtras
import Foundation
@testable import LopecastKit

/// One served test on a `TestClock`. Each direction moves bytes at a steady 40 Mbps of the clock's time from its
/// start, so every reading is known in advance.
final class FakeServedSession: Sendable {
    enum Run: Sendable {
        /// The client ends the test after this long; a UDP test ends with its jitter and loss.
        case endsAfter(Duration, udp: UDPResult? = nil)
        /// Never ends on its own: only `cancel()` ends it.
        case untilCancelled
        /// Throws this at once.
        case fails(any Error)
    }

    /// 5 MB/s: 40 Mbps.
    static let bytesPerSecond: Double = 5_000_000

    let info: ServedTestInfo
    private let clock: TestClock<Duration>
    private let start: TestClock<Duration>.Instant
    private let runBehavior: Run
    private let firstByteArrives: Bool
    private let state = LockIsolated((cancelled: false, waiters: [CheckedContinuation<Void, Never>]()))

    init(
        clock: TestClock<Duration>,
        directions: [ServedDirection],
        duration: Duration = .seconds(10),
        run: Run,
        firstByteArrives: Bool = true
    ) {
        self.clock = clock
        start = clock.now
        info = ServedTestInfo(peer: "192.0.2.7", directions: directions, streams: 2, duration: duration)
        runBehavior = run
        self.firstByteArrives = firstByteArrives
    }

    var wasCancelled: Bool {
        state.value.cancelled
    }

    var session: ServedSession {
        ServedSession(
            peer: info.peer,
            run: { try await self.run() },
            waitForFirstByte: {
                if !self.firstByteArrives {
                    // Longer than any test advances the clock, and ended by cancelling the task, as the real wait is.
                    try await self.clock.sleep(for: .seconds(3600))
                }
            },
            info: { self.info },
            bytes: { _ in
                let elapsed = self.start.duration(to: self.clock.now)
                return Int64(Double(elapsed.components.seconds) * Self.bytesPerSecond
                    + Double(elapsed.components.attoseconds) / 1e18 * Self.bytesPerSecond)
            },
            cancel: { self.cancel() }
        )
    }

    private func run() async throws -> UDPResult? {
        switch runBehavior {
        case let .endsAfter(duration, udp):
            try await clock.sleep(for: duration)
            return udp

        case .untilCancelled:
            await untilCancelled()
            throw CancellationError()

        case let .fails(error):
            throw error
        }
    }

    private func untilCancelled() async {
        await withCheckedContinuation { continuation in
            let resumeNow = state.withValue { state in
                guard !state.cancelled else {
                    return true
                }
                state.waiters.append(continuation)
                return false
            }
            if resumeNow {
                continuation.resume()
            }
        }
    }

    private func cancel() {
        let waiters = state.withValue { state in
            state.cancelled = true
            defer { state.waiters = [] }
            return state.waiters
        }
        waiters.forEach { $0.resume() }
    }
}
