//
//  ServeMeasurement.swift
//  LopecastKit
//
//  Created by Premysl Vlcek on 11.12.2026.
//

import ICMP
import IPerf3
import os

/// One served test, as the measurement sees it: `IPerf3.ServerSession` in the app, a fake in tests.
struct ServedSession: Sendable {
    var peer: String
    /// Runs the test until the client ends it, and returns a UDP test's jitter and loss. Throws how it ended
    /// otherwise.
    var run: @Sendable () async throws -> UDPResult?
    /// Returns at the first byte in either direction.
    var waitForFirstByte: @Sendable () async throws -> Void
    /// The client's request, once it was read and accepted.
    var info: @Sendable () -> ServedTestInfo?
    var bytes: @Sendable (ServedDirection) -> Int64
    /// Ends the test now; the client is told.
    var cancel: @Sendable () -> Void
}

/// The served test's watch: the time limits, a sample of each direction every `sampleInterval` from the first byte,
/// and the result. The bytes are counted by the session; this reads them on its own tick, as the transfer meter does.
struct ServeMeasurement: Sendable {
    let clock: any Clock<Duration>
    let configuration: SpeedTestConfiguration

    /// What the watch knows when the test ends.
    private struct Watch: Sendable {
        var info: ServedTestInfo?
        var stopwatch: Stopwatch?
        var samplers: [ServedDirection: ThroughputSampler] = [:]
        var bytesAtStart: [ServedDirection: Int64] = [:]
        var timedOut = false
    }

    /// Runs `session` to its end and reports it. Returns when the test is over, whichever way it ended.
    func serve(_ session: ServedSession, onEvent: @escaping @Sendable (ServeEvent) -> Void) async {
        let watch = OSAllocatedUnfairLock(initialState: Watch())
        let outcome: Result<UDPResult?, any Error> = await withTaskGroup(
            of: Result<UDPResult?, any Error>?.self
        ) { group in
            group.addTask {
                do {
                    return try await .success(session.run())
                } catch {
                    return .failure(error)
                }
            }
            group.addTask {
                await self.watch(session, state: watch, onEvent: onEvent)
                return nil
            }
            defer { group.cancelAll() }
            while let next = await group.next() {
                if let next {
                    return next
                }
            }
            return .failure(CancellationError())
        }

        let state = watch.withLock { $0 }
        switch outcome {
        case let .success(udp):
            if let result = result(of: session, state, udp: udp) {
                onEvent(.testFinished(result))
            }

        case let .failure(error):
            onEvent(.testEnded(peer: session.peer, state.timedOut ? .timedOut : Self.end(after: error)))
        }
    }

    /// How a test that threw ended.
    static func end(after error: any Error) -> ServedTestEnd {
        switch error as? IPerf3Error {
        case let .requestRefused(code):
            .refused(code: code)

        case .clientTerminated:
            .clientGaveUp

        default:
            .failed
        }
    }

    /// Waits for the first byte for at most the stall timeout, then samples until the test ends; a test still going
    /// a stall timeout after the length it asked for is ended. A timeout cancels the session, which ends `run()`.
    private func watch(
        _ session: ServedSession,
        state: OSAllocatedUnfairLock<Watch>,
        onEvent: @Sendable (ServeEvent) -> Void
    ) async {
        do {
            try await firstByte(of: session)
        } catch is TimeoutError {
            state.withLock { $0.timedOut = true }
            session.cancel()
            return
        } catch {
            // `run()` fails too and reports it.
            return
        }
        guard let info = session.info() else {
            return
        }

        let stopwatch = Stopwatch(clock: clock)
        state.withLock { state in
            state.info = info
            state.stopwatch = stopwatch
            for direction in info.directions {
                state.samplers[direction] = ThroughputSampler(
                    window: configuration.speedWindow,
                    averageFrom: warmUp(direction)
                )
                state.bytesAtStart[direction] = session.bytes(direction)
            }
        }
        onEvent(.testStarted(info))

        let limit = info.duration + configuration.stallTimeout
        var tick = 1
        while true {
            let target = configuration.sampleInterval * tick
            let wait = target - stopwatch.elapsed()
            do {
                if wait > .zero {
                    try await clock.sleep(for: wait)
                }
                try Task.checkCancellation()
            } catch {
                return
            }

            let elapsed = stopwatch.elapsed()
            if elapsed > limit {
                state.withLock { $0.timedOut = true }
                session.cancel()
                return
            }
            let samples = state.withLock { state in
                info.directions.map { direction in
                    let bytes = session.bytes(direction) - (state.bytesAtStart[direction] ?? 0)
                    return (direction, state.samplers[direction]?.add(elapsed: elapsed, totalBytes: bytes))
                }
            }
            for case let (direction, sample?) in samples where target > warmUp(direction) {
                onEvent(.sample(direction, sample))
            }
            // A late wake-up skips the ticks that have passed instead of sampling them all at once.
            tick = Int((elapsed / configuration.sampleInterval).rounded(.down)) + 1
        }
    }

    /// The bytes this device sends count as the network stack takes them, ahead of the line, as an upload's do: the
    /// first second is left out of its samples and average.
    private func warmUp(_ direction: ServedDirection) -> Duration {
        direction == .sent ? configuration.uploadWarmUp : .zero
    }

    private func firstByte(of session: ServedSession) async throws {
        let clock = self.clock
        let timeout = configuration.stallTimeout
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await session.waitForFirstByte()
            }
            group.addTask {
                try await clock.sleep(for: timeout)
                throw TimeoutError()
            }
            defer { group.cancelAll() }
            try await group.next()
        }
    }

    /// The averages from the first byte to the end, with a last reading taken now. Nil for a test that never moved a
    /// byte.
    private func result(of session: ServedSession, _ state: Watch, udp: UDPResult?) -> ServedTestResult? {
        guard let info = state.info, let stopwatch = state.stopwatch else {
            return nil
        }

        let elapsed = stopwatch.elapsed()
        var samplers = state.samplers
        func average(_ direction: ServedDirection) -> Double? {
            guard info.directions.contains(direction) else {
                return nil
            }

            let bytes = session.bytes(direction) - (state.bytesAtStart[direction] ?? 0)
            return samplers[direction]?.add(elapsed: elapsed, totalBytes: bytes).averageMbps
        }
        return ServedTestResult(
            info: info,
            receivedMbps: average(.received),
            sentMbps: average(.sent),
            duration: elapsed,
            udp: udp
        )
    }
}

private struct TimeoutError: Error {}
