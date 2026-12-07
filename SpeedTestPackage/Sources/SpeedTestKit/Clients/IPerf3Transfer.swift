//
//  IPerf3Transfer.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 01.12.2026.
//

import IPerf3
import os

/// One transfer as an iperf3 test: a `ClientSession`, started again while the server turns the connection away.
/// Connecting happens in `waitForFirstByte()`, so the meter's stall timeout covers the connect, the protocol's setup
/// and the retries. All mutable state sits behind one lock.
final class IPerf3Transfer: Sendable {
    private struct State: Sendable {
        var session: ClientSession?
        var isCancelled = false
    }

    private let host: String
    private let port: UInt16
    private let parameters: TestParameters
    private let configuration: TransferConfiguration
    private let clock: any Clock<Duration>
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(
        host: String,
        port: UInt16,
        direction: TransferDirection,
        configuration: TransferConfiguration,
        clock: any Clock<Duration>
    ) {
        self.host = host
        self.port = port
        parameters = TestParameters(
            direction: direction == .download ? .download : .upload,
            parallelStreams: configuration.connections,
            durationSeconds: configuration.iperf3TestSeconds,
            clientVersion: configuration.iperf3ClientVersion
        )
        self.configuration = configuration
        self.clock = clock
    }

    var totalBytes: Int64 {
        currentSession?.totalBytes ?? 0
    }

    /// False once the test was cancelled or a data connection was lost. True while it's still connecting.
    var isAlive: Bool {
        let (session, isCancelled) = state.withLock { ($0.session, $0.isCancelled) }
        guard !isCancelled else {
            return false
        }

        return session?.isAlive ?? true
    }

    /// Connects, sets up the test and returns at the first byte. Call it once. Throws the server's refusal
    /// (`IPerf3Error`), the network's error, and `CancellationError` once `cancel()` was called.
    func waitForFirstByte() async throws {
        let session = try await ConnectRetry.run(
            attempts: configuration.iperf3ConnectAttempts,
            delay: configuration.iperf3RetryDelay,
            clock: clock
        ) {
            let session = try newSession()
            try await session.start()
            return session
        }
        try await session.waitForFirstByte()
    }

    /// Ends the test as iperf3 does, so the server is free again at once, and returns its per-stream results.
    func finish() async -> [StreamStat] {
        guard let results = try? await currentSession?.finish() else {
            return []
        }

        return StreamStat.stats(from: results)
    }

    /// Ends the test now, telling the server if it's running. A retry that hasn't started yet doesn't.
    func cancel() {
        let session = state.withLock { state in
            state.isCancelled = true
            return state.session
        }
        session?.cancel()
    }

    private var currentSession: ClientSession? {
        state.withLock { $0.session }
    }

    /// A fresh session for each attempt (a session starts once), made under the lock unless the transfer was
    /// cancelled, so `cancel()` never misses one.
    private func newSession() throws -> ClientSession {
        try state.withLock { state in
            guard !state.isCancelled else {
                throw CancellationError()
            }

            let session = ClientSession(host: host, port: port, parameters: parameters)
            state.session = session
            return session
        }
    }
}
