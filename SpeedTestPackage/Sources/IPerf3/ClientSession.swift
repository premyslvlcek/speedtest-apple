//
//  ClientSession.swift
//  IPerf3
//
//  Created by Premysl Vlcek on 29.11.2026.
//

import Foundation
import os

/// One iperf3 test against one server, as iperf3's own client runs it.
///
/// `start()` connects, sends the parameters, opens the data connections and returns once the server says the test is
/// running; from then on the bytes are counted. `finish()` ends the test the way iperf3 does (`testEnd`, the results
/// swapped, `done`), so a server that takes one client at a time is free again at once. `cancel()` ends it at any
/// point. There's no clock and no sampling here: the caller decides when to finish and reads `totalBytes` on its own
/// tick. All mutable state sits behind one lock.
public final class ClientSession: Sendable {
    private enum Phase: Sendable {
        case idle
        case starting
        case running(since: ContinuousClock.Instant)
        case finishing
        /// Finished, or failed.
        case ended
        case cancelled
    }

    private struct State: Sendable {
        var phase = Phase.idle
        var control: Connection?
        var streams: [Connection] = []
        var ledger = StreamLedger(streams: 0)
        var waiters: [CheckedContinuation<Void, any Error>] = []

        /// The waiters for the first byte, removed so each is resumed exactly once.
        mutating func takeWaiters() -> [CheckedContinuation<Void, any Error>] {
            defer { waiters = [] }
            return waiters
        }

        /// Every connection, removed so each is cancelled once.
        mutating func takeConnections() -> [Connection] {
            defer {
                control = nil
                streams = []
            }
            return (control.map { [$0] } ?? []) + streams
        }
    }

    /// Upload writes handed to each data connection at a time, so the next one is queued while one is sent.
    private static let sendsInFlight = 4
    /// The most a download read takes at once.
    private static let receiveChunk = 1 << 20

    private let host: String
    private let port: UInt16
    private let parameters: TestParameters
    private let cookie: Cookie
    /// One upload block, allocated once and written over and over by every data connection.
    private let block: Data
    private let state = OSAllocatedUnfairLock(initialState: State())

    public init(host: String, port: UInt16, parameters: TestParameters, cookie: Cookie = .random()) {
        self.host = host
        self.port = port
        self.parameters = parameters
        self.cookie = cookie
        block = parameters.direction == .upload ? Self.randomBlock(count: parameters.blockSize) : Data()
    }

    /// The bytes each data connection moved so far, in the order they were opened. An upload counts bytes as
    /// they're handed to the network, not as the server receives them.
    public var streamBytes: [Int64] {
        state.withLock { $0.ledger.bytes }
    }

    public var totalBytes: Int64 {
        state.withLock { $0.ledger.totalBytes }
    }

    /// True while the test runs and every data connection is still up.
    public var isAlive: Bool {
        state.withLock { state in
            guard case .running = state.phase else {
                return false
            }

            return state.ledger.isAlive
        }
    }

    /// Connects and sets up the test. Returns once it's running and the data connections are moving bytes.
    /// Throws an `IPerf3Error` when the server refuses (`serverBusy`, `serverError`), the network's error when a
    /// connection fails, and `CancellationError` when cancelled. Call it once.
    public func start() async throws {
        try await withTaskCancellationHandler {
            do {
                try await negotiate()
            } catch {
                throw end(after: error)
            }
        } onCancel: {
            cancel()
        }
    }

    /// Returns at the first counted byte. Throws if a data connection is lost first, and `CancellationError` if the
    /// session or the waiting task is cancelled.
    public func waitForFirstByte() async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let immediate: Result<Void, any Error>? = state.withLock { state in
                    if state.ledger.hasFirstByte {
                        return .success(())
                    }
                    // A task cancelled before it got here has already run `onCancel`, with nothing to resume.
                    if case .cancelled = state.phase {
                        return .failure(CancellationError())
                    }
                    if Task.isCancelled {
                        return .failure(CancellationError())
                    }
                    if state.ledger.hasLostStream {
                        return .failure(IPerf3Error.connectionClosed)
                    }
                    state.waiters.append(continuation)
                    return nil
                }
                if let immediate {
                    continuation.resume(with: immediate)
                }
            }
        } onCancel: {
            resumeWaiters(with: .failure(CancellationError()))
        }
    }

    /// Ends the running test as iperf3 does and returns the server's results. The bytes counted up to here are
    /// what the client reports. Closes every connection, whether it succeeds or throws.
    public func finish() async throws -> TestResults {
        try await withTaskCancellationHandler {
            do {
                return try await endTest()
            } catch {
                throw end(after: error)
            }
        } onCancel: {
            cancel()
        }
    }

    /// Ends the test now. A running test tells the server first (`clientTerminate`), as iperf3's client does when
    /// it's interrupted, so the server drops the test at once instead of waiting for it to time out.
    public func cancel() {
        let (connections, control, waiters, tellsServer) = state.withLock { state in
            let tellsServer = switch state.phase {
            case .finishing, .running:
                true

            case .cancelled, .ended, .idle, .starting:
                false
            }
            if case .ended = state.phase {
                return ([Connection](), Connection?.none, [CheckedContinuation<Void, any Error>](), false)
            }
            state.phase = .cancelled
            state.ledger.stop()
            let control = tellsServer ? state.control : nil
            if tellsServer {
                state.control = nil
            }
            return (state.takeConnections(), control, state.takeWaiters(), tellsServer)
        }

        connections.forEach { $0.cancel() }
        if tellsServer, let control {
            // Closed once the byte is on its way: cancelling straight away could drop it.
            control.connection.send(
                content: Data([ProtocolState.clientTerminate.byte]),
                completion: .contentProcessed { _ in control.cancel() }
            )
        }
        waiters.forEach { $0.resume(throwing: CancellationError()) }
    }
}

// MARK: - The conversation

private extension ClientSession {
    func negotiate() async throws {
        let control = try register { state in
            guard case .idle = state.phase else {
                throw IPerf3Error.testNotRunning
            }

            state.phase = .starting
            let control = Connection(host: host, port: port, noDelay: true)
            state.control = control
            return control
        }
        try await control.open()
        try await control.send(cookie.bytes)

        while true {
            let next = try await control.receiveState()
            switch next {
            case .parameterExchange:
                try await control.send(JSONFrame.encode(JSONEncoder().encode(parameters)))

            case .createStreams:
                try await openStreams()

            case .testStart:
                continue

            case .testRunning:
                try startCounting()
                return

            default:
                throw try await failure(at: next, on: control)
            }
        }
    }

    /// Opens the data connections one after another, each starting with the cookie. The server numbers them in the
    /// order it accepts them, so they must not race each other: the results matched to each id depend on it.
    func openStreams() async throws {
        for _ in 0 ..< parameters.parallelStreams {
            let stream = try register { state in
                let stream = Connection(host: host, port: port, noDelay: false)
                state.streams.append(stream)
                return stream
            }
            try await stream.open()
            try await stream.send(cookie.bytes)
        }
    }

    func startCounting() throws {
        let streams = try register { state in
            state.ledger = StreamLedger(streams: state.streams.count)
            state.phase = .running(since: .now)
            return state.streams
        }
        for (index, stream) in streams.enumerated() {
            switch parameters.direction {
            case .download:
                receive(on: stream, index: index)

            case .upload:
                for _ in 0 ..< Self.sendsInFlight {
                    send(on: stream, index: index)
                }
            }
        }
    }

    func endTest() async throws -> TestResults {
        let (control, streamBytes, elapsed) = try state.withLock { state in
            guard case let .running(since) = state.phase, let control = state.control else {
                if case .cancelled = state.phase {
                    throw CancellationError()
                }
                throw IPerf3Error.testNotRunning
            }

            state.phase = .finishing
            state.ledger.stop()
            return (control, state.ledger.bytes, since.duration(to: .now))
        }

        try await control.send(ProtocolState.testEnd)
        try await control.expect(.exchangeResults, session: self)
        let ours = TestResults.client(streamBytes: streamBytes, endTime: elapsed.seconds)
        try await control.send(JSONFrame.encode(JSONEncoder().encode(ours)))
        let length = try await JSONFrame.bodyLength(header: control.receive(exactly: JSONFrame.headerLength))
        let theirs = try await JSONDecoder().decode(TestResults.self, from: control.receive(exactly: length))
        try await control.expect(.displayResults, session: self)
        try await control.send(ProtocolState.done)

        let connections = state.withLock { state in
            state.phase = .ended
            return state.takeConnections()
        }
        connections.forEach { $0.cancel() }
        return theirs
    }

    /// The error a state byte stands for when it isn't the one the conversation expects. A `serverError` reads its
    /// two numbers first.
    func failure(at state: ProtocolState, on control: Connection) async throws -> any Error {
        switch state {
        case .accessDenied:
            IPerf3Error.serverBusy

        case .serverError:
            try await IPerf3Error(
                serverErrorPayload: control.receive(exactly: IPerf3Error.serverErrorPayloadLength)
            ) ?? IPerf3Error.malformedFrame

        case .serverTerminate:
            IPerf3Error.serverTerminated

        default:
            IPerf3Error.unexpectedState(state.byte)
        }
    }

    /// Runs `change` under the lock unless the session was cancelled, so no connection is created after `cancel()`
    /// has closed the others.
    private func register<T: Sendable>(_ change: @Sendable (inout State) throws -> T) throws -> T {
        try state.withLock { state in
            if case .cancelled = state.phase {
                throw CancellationError()
            }
            return try change(&state)
        }
    }

    /// Closes every connection after `start()` or `finish()` failed, and returns the error to throw: a
    /// `CancellationError` when the session was cancelled, whatever the connections then threw.
    func end(after error: any Error) -> any Error {
        let (connections, waiters, wasCancelled) = state.withLock { state in
            let wasCancelled = if case .cancelled = state.phase {
                true
            } else {
                false
            }
            if !wasCancelled {
                state.phase = .ended
            }
            state.ledger.stop()
            return (state.takeConnections(), state.takeWaiters(), wasCancelled)
        }
        connections.forEach { $0.cancel() }
        let thrown: any Error = wasCancelled ? CancellationError() : error
        waiters.forEach { $0.resume(throwing: thrown) }
        return thrown
    }
}

// MARK: - The data connections

private extension ClientSession {
    /// Reads and counts until the connection closes. After `finish()` it keeps reading without counting, so a
    /// server still writing isn't held up before it gets `testEnd`; `finish()` closes the connection at the end.
    func receive(on stream: Connection, index: Int) {
        stream.connection.receive(
            minimumIncompleteLength: 1,
            maximumLength: Self.receiveChunk
        ) { data, _, isComplete, error in
            if let data, !data.isEmpty {
                self.count(data.count, stream: index)
            }
            guard error == nil, !isComplete else {
                self.loseStream()
                return
            }

            self.receive(on: stream, index: index)
        }
    }

    /// Writes the block over and over until the test stops or the connection fails.
    func send(on stream: Connection, index: Int) {
        stream.connection.send(content: block, completion: .contentProcessed { error in
            guard error == nil else {
                self.loseStream()
                return
            }
            guard self.count(self.block.count, stream: index) else {
                return
            }

            self.send(on: stream, index: index)
        })
    }

    /// Counts bytes and wakes the first-byte waiters on the first ones. Returns whether the test is still counting.
    @discardableResult
    func count(_ bytes: Int, stream: Int) -> Bool {
        let (isFirstByte, isStopped) = state.withLock { state in
            (state.ledger.count(Int64(bytes), stream: stream), state.ledger.isStopped)
        }
        if isFirstByte {
            resumeWaiters(with: .success(()))
        }
        return !isStopped
    }

    func loseStream() {
        let waiters = state.withLock { state in
            state.ledger.loseStream()
            return state.ledger.hasLostStream ? state.takeWaiters() : []
        }
        waiters.forEach { $0.resume(throwing: IPerf3Error.connectionClosed) }
    }

    func resumeWaiters(with result: Result<Void, any Error>) {
        let waiters = state.withLock { $0.takeWaiters() }
        waiters.forEach { $0.resume(with: result) }
    }

    static func randomBlock(count: Int) -> Data {
        var data = Data(count: count)
        data.withUnsafeMutableBytes { buffer in
            guard let base = buffer.baseAddress else {
                return
            }

            arc4random_buf(base, buffer.count)
        }
        return data
    }
}

// MARK: - Control messages

private extension Connection {
    func send(_ state: ProtocolState) async throws {
        try await send(Data([state.byte]))
    }

    func receiveState() async throws -> ProtocolState {
        guard let byte = try await receive(exactly: 1).first else {
            throw IPerf3Error.connectionClosed
        }
        guard let state = ProtocolState(byte: byte) else {
            throw IPerf3Error.unexpectedState(byte)
        }

        return state
    }

    /// Reads the next state byte and throws unless it's `expected`.
    func expect(_ expected: ProtocolState, session: ClientSession) async throws {
        let next = try await receiveState()
        guard next == expected else {
            throw try await session.failure(at: next, on: self)
        }
    }
}

private extension Duration {
    var seconds: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
