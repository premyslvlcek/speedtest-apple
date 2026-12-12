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
        /// UDP: what a download received, and how many datagrams an upload sent.
        var udpReceived = UDPReceiveLedger()
        var udpSentPackets = 0
        /// UDP: the task that paces an upload's datagrams.
        var udpSender: Task<Void, Never>?
        /// UDP: whether the server's handshake reply has come; until then datagrams go to the inbox.
        var isUDPConnected = false
        /// UDP: a download's datagrams that came after the handshake but before `testRunning` reached this side (the
        /// server starts sending as it sends it), with when each arrived. Counted when the test starts running.
        var udpEarly: [(datagram: Data, arrivedAt: Double)] = []

        /// The waiters for the first byte, removed so each is resumed exactly once.
        mutating func takeWaiters() -> [CheckedContinuation<Void, any Error>] {
            defer { waiters = [] }
            return waiters
        }

        /// Every connection, removed so each is cancelled once. Stops an upload's UDP sender with them.
        mutating func takeConnections() -> [Connection] {
            defer {
                control = nil
                streams = []
                udpSender?.cancel()
                udpSender = nil
            }
            return (control.map { [$0] } ?? []) + streams
        }
    }

    /// Upload writes handed to each data connection at a time, so the next one is queued while one is sent.
    private static let sendsInFlight = 4
    /// The most a download read takes at once.
    private static let receiveChunk = 1 << 20
    /// How often a UDP upload catches up with its rate: iperf3's default pacing timer, 1 ms.
    private static let pacingInterval: Duration = .milliseconds(1)

    private let host: String
    private let port: UInt16
    private let parameters: TestParameters
    private let cookie: Cookie
    /// One upload block, allocated once and written over and over by every data connection. A UDP upload stamps a
    /// header on a copy of it for each datagram.
    private let block: Data
    /// Paces a UDP upload and times the handshake's tries.
    private let clock: any Clock<Duration>
    /// Times UDP datagrams: when each was sent, and when each arrived.
    private let stopwatch: Stopwatch
    /// UDP: the datagrams that come before the test runs, for the handshake.
    private let inbox = DatagramInbox()
    private let state = OSAllocatedUnfairLock(initialState: State())

    public init(
        host: String,
        port: UInt16,
        parameters: TestParameters,
        cookie: Cookie = .random(),
        clock: any Clock<Duration> = ContinuousClock()
    ) {
        self.host = host
        self.port = port
        self.parameters = parameters
        self.cookie = cookie
        self.clock = clock
        stopwatch = Stopwatch(clock: clock)
        block = parameters.direction == .upload ? .randomBlock(count: parameters.blockSize) : Data()
    }

    /// A UDP download's counts so far: bytes, datagrams, lost, out of order, jitter. Empty for anything else; a UDP
    /// upload's come from the server, in `finish()`'s results.
    public var udpReceived: UDPReceiveLedger {
        state.withLock { $0.udpReceived }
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
                try await control.sendFrame(parameters)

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
        if case .udp = parameters.transport {
            try await openUDPStream()
            return
        }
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
        let (streams, hasFirstByte) = try register { state in
            state.ledger = StreamLedger(streams: state.streams.count)
            state.phase = .running(since: .now)
            let early = state.udpEarly
            state.udpEarly = []
            let firstBytes = early.map { Self.count($0.datagram, arrivedAt: $0.arrivedAt, in: &state) }
            return (state.streams, firstBytes.contains(true))
        }
        if hasFirstByte {
            resumeWaiters(with: .success(()))
        }
        if case let .udp(bitsPerSecond) = parameters.transport {
            // A download's datagrams are counted as they arrive, from here on.
            if parameters.direction == .upload, let stream = streams.first {
                sendUDP(on: stream, bitsPerSecond: bitsPerSecond)
            }
            return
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
        let (control, mine) = try state.withLock { state in
            guard case let .running(since) = state.phase, let control = state.control else {
                if case .cancelled = state.phase {
                    throw CancellationError()
                }
                throw IPerf3Error.testNotRunning
            }

            state.phase = .finishing
            state.ledger.stop()
            state.udpSender?.cancel()
            state.udpSender = nil
            return (control, results(of: state, endTime: since.duration(to: .now).seconds))
        }

        try await control.send(ProtocolState.testEnd)
        try await control.expect(.exchangeResults, session: self)
        try await control.sendFrame(mine)
        let theirs = try await JSONDecoder().decode(TestResults.self, from: control.receiveFrame())
        try await control.expect(.displayResults, session: self)
        try await control.send(ProtocolState.done)

        let connections = state.withLock { state in
            state.phase = .ended
            return state.takeConnections()
        }
        connections.forEach { $0.cancel() }
        return theirs
    }

    /// What this side reports in the exchange: the bytes per data connection, or a UDP stream's counts.
    private func results(of state: State, endTime: Double) -> TestResults {
        switch (parameters.transport, parameters.direction) {
        case (.tcp, _):
            .measured(streamBytes: state.ledger.bytes, endTime: endTime, isSender: parameters.direction == .upload)

        case (.udp, .upload):
            .measuredUDP(sent: (bytes: state.ledger.totalBytes, packets: state.udpSentPackets), endTime: endTime)

        case (.udp, .download):
            .measuredUDP(received: state.udpReceived, endTime: endTime)
        }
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
}

// MARK: - Control messages

private extension ClientSession {
    /// Opens the one UDP data socket and connects it (`UDPHandshake`). Every datagram goes through
    /// `receivedDatagram` from here on: to the handshake until the test runs, then to the counts.
    func openUDPStream() async throws {
        let stream = try register { state in
            let stream = Connection(udpHost: host, port: port)
            state.streams.append(stream)
            return stream
        }
        try await stream.open()
        stream.receiveDatagrams {
            self.receivedDatagram($0)
        } ended: {
            self.loseStream()
        }
        try await UDPHandshake.connect(
            clock: clock,
            // Not `Connection.send`: a try cut short by the reply mustn't cancel the socket.
            send: { stream.connection.send(content: UDPHandshake.connect, completion: .idempotent) },
            receive: { try await self.inbox.next() }
        )
        inbox.close()
    }

    func receivedDatagram(_ datagram: Data) {
        let arrivedAt = stopwatch.elapsed().seconds
        let isFirstByte: Bool? = state.withLock { state in
            guard state.isUDPConnected else {
                // Marked here, not once the handshake returns: the server's first datagram can come in between.
                state.isUDPConnected = UDPHandshake.isReply(datagram)
                return nil
            }
            guard case .running = state.phase else {
                state.udpEarly.append((datagram, arrivedAt))
                return false
            }

            return Self.count(datagram, arrivedAt: arrivedAt, in: &state)
        }
        switch isFirstByte {
        case nil:
            inbox.deliver(datagram)

        case true?:
            resumeWaiters(with: .success(()))

        case false?:
            break
        }
    }

    /// Counts a download's datagram. Returns whether it was the first byte.
    private static func count(_ datagram: Data, arrivedAt: Double, in state: inout State) -> Bool {
        guard !state.ledger.isStopped, let header = UDPDatagramHeader(datagram: datagram) else {
            return false
        }

        state.udpReceived.record(header, size: datagram.count, arrivedAt: arrivedAt)
        return state.ledger.count(Int64(datagram.count), stream: 0)
    }

    /// Sends datagrams at the rate until the test stops: every pacing interval, as many as the time since the start
    /// allows, so a late wake-up catches up instead of slowing the rate. The first goes out at once.
    func sendUDP(on stream: Connection, bitsPerSecond: Int) {
        let bytesPerSecond = Double(bitsPerSecond) / 8
        let clock = clock
        let start = stopwatch.elapsed()
        let task = Task { [block] in
            var sent = 0.0
            var sequence: UInt32 = 0
            while !Task.isCancelled {
                let due = bytesPerSecond * (stopwatch.elapsed() - start).seconds
                while sequence == 0 || sent < due {
                    sequence &+= 1
                    var datagram = block
                    UDPDatagramHeader(sentAt: stopwatch.elapsed(), sequence: sequence).write(into: &datagram)
                    stream.connection.send(content: datagram, completion: .contentProcessed { error in
                        if error != nil {
                            self.loseStream()
                        }
                    })
                    sent += Double(datagram.count)
                    guard countSent(datagram.count, sequence: sequence) else {
                        return
                    }
                }
                do {
                    try await clock.sleep(for: Self.pacingInterval)
                } catch {
                    return
                }
            }
        }
        let isStopped = state.withLock { state in
            state.udpSender = task
            return state.ledger.isStopped
        }
        if isStopped {
            task.cancel()
        }
    }

    /// Counts a sent datagram. Returns whether the test is still counting.
    func countSent(_ bytes: Int, sequence: UInt32) -> Bool {
        let (isFirstByte, isStopped) = state.withLock { state in
            guard !state.ledger.isStopped else {
                return (false, true)
            }

            state.udpSentPackets = Int(sequence)
            return (state.ledger.count(Int64(bytes), stream: 0), false)
        }
        if isFirstByte {
            resumeWaiters(with: .success(()))
        }
        return !isStopped
    }
}

private extension Connection {
    /// Reads the next state byte and throws unless it's `expected`.
    func expect(_ expected: ProtocolState, session: ClientSession) async throws {
        let next = try await receiveState()
        guard next == expected else {
            throw try await session.failure(at: next, on: self)
        }
    }
}
