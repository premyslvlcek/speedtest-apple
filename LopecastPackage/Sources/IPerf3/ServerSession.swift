//
//  ServerSession.swift
//  IPerf3
//
//  Created by Premysl Vlcek on 11.12.2026.
//

import Foundation
import Network
import os

/// One iperf3 test, from the server's side: the other half of `ClientSession`.
///
/// `IPerf3Listener` creates it for a control connection whose cookie it has read, and hands it the test's data
/// connections as they arrive. `run()` plays iperf3's server: it asks for the parameters, refuses what `ServerLimits`
/// doesn't allow, waits for the data connections, counts what the client sends and sends what the client reads until
/// `testEnd`, then swaps results. A UDP test (`-u`) has no data connections: the listener hands it each UDP flow
/// whose handshake it has read, and the session answers it, then counts the datagrams the client sends or paces its
/// own. `cancel()` ends it at any point and tells the client (`serverTerminate`). The clock paces UDP and times its
/// datagrams; the caller decides how long to wait and reads the bytes on its own tick. All mutable state sits behind
/// one lock.
public final class ServerSession: Sendable {
    private enum Phase: Sendable {
        case awaitingParameters
        case creatingStreams(ClientRequest)
        case running(ClientRequest, since: ContinuousClock.Instant)
        case exchangingResults
        /// Finished, refused or failed.
        case ended
        case cancelled
    }

    private struct State: Sendable {
        var phase = Phase.awaitingParameters
        var control: Connection?
        var streams: [Connection] = []
        /// What the client sends, one entry per data connection it sends on.
        var received = StreamLedger(streams: 0)
        /// What this server sends, one entry per data connection the client reads.
        var sent = StreamLedger(streams: 0)
        /// `run()` waiting for the last data connection.
        var streamsWaiter: CheckedContinuation<Void, any Error>?
        var firstByteWaiters: [CheckedContinuation<Void, any Error>] = []
        /// UDP, per stream: what the client sent, as received; the datagrams sent; the marks for the report.
        var udpReceived: [UDPReceiveLedger] = []
        var udpSentPackets: [Int] = []
        var udpSeconds: [UDPSecondMarks] = []
        /// UDP: the tasks that pace what this server sends, and when the test started on the stopwatch.
        var udpSenders: [Task<Void, Never>] = []
        var udpStart = Duration.zero

        var hasFirstByte: Bool {
            received.hasFirstByte || sent.hasFirstByte
        }

        /// Every connection, removed so each is cancelled once. Stops the UDP senders with them.
        mutating func takeConnections() -> [Connection] {
            defer {
                control = nil
                streams = []
                udpSenders.forEach { $0.cancel() }
                udpSenders = []
            }
            return (control.map { [$0] } ?? []) + streams
        }

        mutating func takeFirstByteWaiters() -> [CheckedContinuation<Void, any Error>] {
            defer { firstByteWaiters = [] }
            return firstByteWaiters
        }

        mutating func stopCounting() {
            received.stop()
            sent.stop()
        }
    }

    /// Writes handed to each sending data connection at a time, so the next one is queued while one is sent.
    private static let sendsInFlight = 4
    /// The most a read takes at once.
    private static let receiveChunk = 1 << 20
    /// How often a UDP sender catches up with its rate: iperf3's default pacing timer, 1 ms.
    private static let pacingInterval: Duration = .milliseconds(1)

    /// The client's address, as the control connection came from it.
    public let peer: String
    let cookie: Data
    private let limits: ServerLimits
    /// Paces UDP.
    private let clock: any Clock<Duration>
    /// Times UDP datagrams: when each was sent, and when each arrived.
    private let stopwatch: Stopwatch
    private let state: OSAllocatedUnfairLock<State>

    init(control: Connection, cookie: Data, limits: ServerLimits, clock: any Clock<Duration> = ContinuousClock()) {
        peer = control.connection.endpoint.hostDescription
        self.cookie = cookie
        self.limits = limits
        self.clock = clock
        stopwatch = Stopwatch(clock: clock)
        state = OSAllocatedUnfairLock(initialState: State(control: control))
    }

    /// The test the client asked for, once it's been read and accepted.
    public var request: ClientRequest? {
        state.withLock { state in
            switch state.phase {
            case let .creatingStreams(request), let .running(request, _):
                request

            case .awaitingParameters, .cancelled, .ended, .exchangingResults:
                nil
            }
        }
    }

    /// The bytes received from the client so far, all data connections together.
    public var receivedBytes: Int64 {
        state.withLock { $0.received.totalBytes }
    }

    /// The bytes handed to the network for the client so far, all data connections together.
    public var sentBytes: Int64 {
        state.withLock { $0.sent.totalBytes }
    }

    /// Runs the test to its end and returns what was measured. Throws `requestRefused` when the request was refused,
    /// `clientTerminated` when the client gave up, `CancellationError` after `cancel()`, and the network's or the
    /// protocol's error otherwise. Every connection is closed when it returns or throws. Call it once.
    public func run() async throws -> ServedTest {
        try await withTaskCancellationHandler {
            do {
                return try await serve()
            } catch {
                throw end(after: error)
            }
        } onCancel: {
            cancel()
        }
    }

    /// Returns at the first byte counted in either direction. Throws if a data connection is lost first, and
    /// `CancellationError` if the session or the waiting task is cancelled.
    public func waitForFirstByte() async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let immediate: Result<Void, any Error>? = state.withLock { state in
                    if state.hasFirstByte {
                        return .success(())
                    }
                    if case .cancelled = state.phase {
                        return .failure(CancellationError())
                    }
                    if Task.isCancelled {
                        return .failure(CancellationError())
                    }
                    if state.received.hasLostStream || state.sent.hasLostStream {
                        return .failure(IPerf3Error.connectionClosed)
                    }
                    state.firstByteWaiters.append(continuation)
                    return nil
                }
                if let immediate {
                    continuation.resume(with: immediate)
                }
            }
        } onCancel: {
            let waiters = state.withLock { $0.takeFirstByteWaiters() }
            waiters.forEach { $0.resume(throwing: CancellationError()) }
        }
    }

    /// Ends the test now. The client is told (`serverTerminate`), as iperf3's server does when it's stopped, so it
    /// reports the end instead of waiting.
    public func cancel() {
        typealias Taken = (
            connections: [Connection],
            control: Connection?,
            streamsWaiter: CheckedContinuation<Void, any Error>?,
            firstByteWaiters: [CheckedContinuation<Void, any Error>]
        )
        let (connections, control, streamsWaiter, firstByteWaiters) = state.withLock { state -> Taken in
            switch state.phase {
            case .cancelled, .ended:
                return ([], nil, nil, [])

            case .awaitingParameters, .creatingStreams, .exchangingResults, .running:
                break
            }
            state.phase = .cancelled
            state.stopCounting()
            let control = state.control
            state.control = nil
            let streamsWaiter = state.streamsWaiter
            state.streamsWaiter = nil
            return (state.takeConnections(), control, streamsWaiter, state.takeFirstByteWaiters())
        }

        connections.forEach { $0.cancel() }
        if let control {
            // Closed once the byte is on its way: cancelling straight away could drop it.
            control.connection.send(
                content: Data([ProtocolState.serverTerminate.byte]),
                completion: .contentProcessed { _ in control.cancel() }
            )
        }
        streamsWaiter?.resume(throwing: CancellationError())
        firstByteWaiters.forEach { $0.resume(throwing: CancellationError()) }
    }

    /// Takes a data connection whose cookie the listener has read, or, with no cookie, a UDP flow whose handshake it
    /// has read. False unless the test is still waiting for that kind of stream (and for TCP, the cookie is this
    /// test's): the listener then refuses a TCP connection as busy, and drops a UDP flow.
    func attach(_ stream: Connection, cookie: Data?) -> Bool {
        let (accepted, waiter) = state.withLock { state -> (Bool, CheckedContinuation<Void, any Error>?) in
            // A TCP data connection carries this test's cookie; a UDP flow carries none.
            let isThisTestsKind = { (request: ClientRequest) in
                if let cookie {
                    cookie == self.cookie && !request.isUDP
                } else {
                    request.isUDP
                }
            }
            guard case let .creatingStreams(request) = state.phase, isThisTestsKind(request),
                  state.streams.count < request.dataConnectionCount
            else {
                return (false, nil)
            }

            state.streams.append(stream)
            if cookie == nil {
                answerUDP(on: stream, index: state.streams.count - 1)
            }
            guard state.streams.count == request.dataConnectionCount else {
                return (true, nil)
            }

            let waiter = state.streamsWaiter
            state.streamsWaiter = nil
            return (true, waiter)
        }
        waiter?.resume()
        return accepted
    }

    /// True until the test has ended one way or another: the listener refuses a second client meanwhile.
    var isActive: Bool {
        state.withLock { state in
            switch state.phase {
            case .cancelled, .ended:
                false

            case .awaitingParameters, .creatingStreams, .exchangingResults, .running:
                true
            }
        }
    }
}

/// What a finished test measured on the server.
public struct ServedTest: Sendable, Equatable {
    public var request: ClientRequest
    /// The bytes received on each data connection the client sent on, in the order they were opened.
    public var receivedBytes: [Int64]
    /// The bytes sent on each data connection the client read, in the order they were opened.
    public var sentBytes: [Int64]
    /// From `testRunning` to `testEnd`.
    public var duration: Duration
    /// The results the client sent at the end.
    public var clientResults: TestResults
    /// UDP: what the receiving side counted, this server's or the client's; `nil` for TCP.
    public var udp: UDPTotals?

    public init(
        request: ClientRequest,
        receivedBytes: [Int64],
        sentBytes: [Int64],
        duration: Duration,
        clientResults: TestResults,
        udp: UDPTotals? = nil
    ) {
        self.request = request
        self.receivedBytes = receivedBytes
        self.sentBytes = sentBytes
        self.duration = duration
        self.clientResults = clientResults
        self.udp = udp
    }
}

// MARK: - The conversation

private extension ServerSession {
    func serve() async throws -> ServedTest {
        let control = try register { $0.control }
        guard let control else {
            throw CancellationError()
        }

        try await control.send(.parameterExchange)
        let request = try await JSONDecoder().decode(ClientRequest.self, from: control.receiveFrame())
        if let code = limits.refusal(of: request) {
            try await control.send(
                Data([ProtocolState.serverError.byte]) + IPerf3Error.serverErrorPayload(code: code)
            )
            throw IPerf3Error.requestRefused(code: code)
        }

        try register { $0.phase = .creatingStreams(request) }
        try await control.send(.createStreams)
        try await waitForStreams()
        try await control.send(.testStart)
        try startCounting(request)
        try await control.send(.testRunning)

        let next = try await control.receiveState()
        switch next {
        case .testEnd:
            break

        case .clientTerminate:
            throw IPerf3Error.clientTerminated

        default:
            throw IPerf3Error.unexpectedState(next.byte)
        }

        let (mine, received, sent, elapsed) = try register { state in
            guard case let .running(_, since) = state.phase else {
                throw IPerf3Error.testNotRunning
            }

            state.phase = .exchangingResults
            state.stopCounting()
            let elapsed = since.duration(to: .now)
            return (
                Self.results(of: state, request: request, endTime: elapsed.seconds),
                state.received.bytes,
                state.sent.bytes,
                elapsed
            )
        }

        try await control.send(.exchangeResults)
        let theirs = try await JSONDecoder().decode(TestResults.self, from: control.receiveFrame())
        try await control.sendFrame(mine)
        try await control.send(.displayResults)
        // iperf3's client sends `done` and closes; one that closes without it has still seen the results.
        _ = try? await control.receiveState()

        let connections = state.withLock { state in
            state.phase = .ended
            return state.takeConnections()
        }
        connections.forEach { $0.cancel() }
        return ServedTest(
            request: request,
            receivedBytes: received,
            sentBytes: sent,
            duration: elapsed,
            clientResults: theirs,
            udp: request.isUDP ? (request.direction == .clientSends ? mine : theirs).udpTotals : nil
        )
    }

    /// What this server reports in the exchange: the bytes per data connection, or the UDP streams' counts with the
    /// report when the client asked for it.
    private static func results(of state: State, request: ClientRequest, endTime: Double) -> TestResults {
        guard request.isUDP else {
            return .measured(
                streamBytes: inOpeningOrder(request: request, received: state.received.bytes, sent: state.sent.bytes),
                endTime: endTime,
                isSender: request.direction != .clientSends
            )
        }

        let isReceiver = request.direction == .clientSends
        var results: TestResults
        let totals: [UDPMark]
        if isReceiver {
            results = .measuredUDP(received: state.udpReceived, endTime: endTime)
            totals = state.udpReceived.map(UDPMark.init)
        } else {
            let sent = zip(state.sent.bytes, state.udpSentPackets).map { (bytes: $0, packets: $1) }
            results = .measuredUDP(sent: sent, endTime: endTime)
            totals = sent.map { UDPMark(bytes: $0.bytes, packets: $0.packets) }
        }
        if request.asksForServerOutput {
            let streams = zip(StreamID.ids(count: totals.count), zip(state.udpSeconds, totals)).map {
                UDPServerReport.Stream(id: $0, seconds: $1.0, total: $1.1)
            }
            results.serverOutputText = UDPServerReport.text(streams: streams, end: endTime, isReceiver: isReceiver)
        }
        return results
    }

    /// Returns once `attach` has taken every data connection the request needs.
    func waitForStreams() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            let immediate: Result<Void, any Error>? = state.withLock { state in
                guard case let .creatingStreams(request) = state.phase else {
                    return .failure(CancellationError())
                }
                if state.streams.count == request.dataConnectionCount {
                    return .success(())
                }
                state.streamsWaiter = continuation
                return nil
            }
            if let immediate {
                continuation.resume(with: immediate)
            }
        }
    }

    /// Starts reading what the client sends and writing what it reads. With `--bidir` the client's first half of the
    /// data connections carry what it sends, the second half what it reads (as captured from iperf 3.22.1).
    func startCounting(_ request: ClientRequest) throws {
        let streams = try register { state in
            let count = request.parallelStreams
            switch request.direction {
            case .clientSends:
                state.received = StreamLedger(streams: count)
                state.sent = StreamLedger(streams: 0)

            case .serverSends:
                state.received = StreamLedger(streams: 0)
                state.sent = StreamLedger(streams: count)

            case .both:
                state.received = StreamLedger(streams: count)
                state.sent = StreamLedger(streams: count)
            }
            if request.isUDP {
                state.udpReceived = Array(repeating: UDPReceiveLedger(), count: count)
                state.udpSentPackets = Array(repeating: 0, count: count)
                state.udpSeconds = Array(repeating: UDPSecondMarks(), count: count)
                state.udpStart = stopwatch.elapsed()
            }
            state.phase = .running(request, since: .now)
            return state.streams
        }

        if request.isUDP {
            // The flows were answered and read from `attach` on; the client sends once it reads `testRunning`.
            if request.direction == .serverSends {
                for (index, stream) in streams.enumerated() {
                    sendUDP(on: stream, index: index, request: request)
                }
            }
            return
        }

        let receiving = request.direction == .serverSends ? 0 : request.parallelStreams
        let block = request.direction == .clientSends ? Data() : Data.randomBlock(count: request.blockSize)
        for (index, stream) in streams.enumerated() {
            if index < receiving {
                receive(on: stream, index: index)
            } else {
                for _ in 0 ..< Self.sendsInFlight {
                    send(block, on: stream, index: index - receiving)
                }
            }
        }
    }

    /// The bytes per data connection in the order they were opened, which is how iperf3 numbers them in the results.
    static func inOpeningOrder(request: ClientRequest, received: [Int64], sent: [Int64]) -> [Int64] {
        switch request.direction {
        case .clientSends:
            received

        case .serverSends:
            sent

        case .both:
            received + sent
        }
    }

    /// Runs `change` under the lock unless the session was cancelled, so nothing starts after `cancel()`.
    private func register<T: Sendable>(_ change: @Sendable (inout State) throws -> T) throws -> T {
        try state.withLock { state in
            if case .cancelled = state.phase {
                throw CancellationError()
            }
            return try change(&state)
        }
    }

    /// Closes every connection after `run()` failed, and returns the error to throw: a `CancellationError` when the
    /// session was cancelled, whatever the connections then threw.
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
            state.stopCounting()
            return (state.takeConnections(), state.takeFirstByteWaiters(), wasCancelled)
        }
        connections.forEach { $0.cancel() }
        let thrown: any Error = wasCancelled ? CancellationError() : error
        waiters.forEach { $0.resume(throwing: thrown) }
        return thrown
    }
}

// MARK: - The data connections

private extension ServerSession {
    /// Reads and counts until the connection closes. After `testEnd` it keeps reading without counting, so a client
    /// still writing isn't held up; the end of `run()` closes the connection.
    func receive(on stream: Connection, index: Int) {
        stream.connection.receive(
            minimumIncompleteLength: 1,
            maximumLength: Self.receiveChunk
        ) { data, _, isComplete, error in
            if let data, !data.isEmpty {
                self.count(data.count, received: true, index: index)
            }
            guard error == nil, !isComplete else {
                self.loseStream()
                return
            }

            self.receive(on: stream, index: index)
        }
    }

    /// Writes the block over and over until the test stops or the connection fails.
    func send(_ block: Data, on stream: Connection, index: Int) {
        stream.connection.send(content: block, completion: .contentProcessed { error in
            guard error == nil else {
                self.loseStream()
                return
            }
            guard self.count(block.count, received: false, index: index) else {
                return
            }

            self.send(block, on: stream, index: index)
        })
    }

    /// Answers a UDP flow's handshake, and reads it until the test ends: a repeated handshake (the reply was lost)
    /// gets the reply again; once the test runs, what the client sends is counted.
    func answerUDP(on stream: Connection, index: Int) {
        stream.connection.send(content: UDPHandshake.reply, completion: .idempotent)
        stream.receiveDatagrams { datagram in
            if datagram == UDPHandshake.connect {
                stream.connection.send(content: UDPHandshake.reply, completion: .idempotent)
            } else {
                self.receivedDatagram(datagram, index: index)
            }
        } ended: {
            self.loseStream()
        }
    }

    func receivedDatagram(_ datagram: Data, index: Int) {
        let arrivedAt = stopwatch.elapsed()
        let counted = state.withLock { state -> Bool in
            guard case let .running(request, _) = state.phase, request.direction == .clientSends,
                  !state.received.isStopped, state.udpReceived.indices.contains(index),
                  let header = UDPDatagramHeader(datagram: datagram)
            else {
                return false
            }

            let counted = UDPMark(state.udpReceived[index])
            state.udpSeconds[index].pass((arrivedAt - state.udpStart).seconds, counted: counted)
            state.udpReceived[index].record(header, size: datagram.count, arrivedAt: arrivedAt.seconds)
            return true
        }
        if counted {
            count(datagram.count, received: true, index: index)
        }
    }

    /// Sends datagrams at the request's rate until the test stops: every pacing interval, as many as the time since
    /// the start allows, so a late wake-up catches up instead of slowing the rate. The first goes out at once.
    func sendUDP(on stream: Connection, index: Int, request: ClientRequest) {
        let bytesPerSecond = Double(request.bitsPerSecond) / 8
        let block = Data.randomBlock(count: request.blockSize)
        let clock = clock
        let stopwatch = stopwatch
        let task = Task {
            let start = stopwatch.elapsed()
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
                    guard countSent(datagram.count, sequence: sequence, index: index) else {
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
            state.udpSenders.append(task)
            return state.sent.isStopped
        }
        if isStopped {
            task.cancel()
        }
    }

    /// Counts a sent datagram. Returns whether the test is still counting.
    func countSent(_ bytes: Int, sequence: UInt32, index: Int) -> Bool {
        let elapsed = stopwatch.elapsed()
        let isCounting = state.withLock { state -> Bool in
            guard !state.sent.isStopped, state.udpSentPackets.indices.contains(index) else {
                return false
            }

            let counted = UDPMark(bytes: state.sent.bytes[index], packets: state.udpSentPackets[index])
            state.udpSeconds[index].pass((elapsed - state.udpStart).seconds, counted: counted)
            state.udpSentPackets[index] = Int(sequence)
            return true
        }
        return isCounting && count(bytes, received: false, index: index)
    }

    /// Counts bytes and wakes the first-byte waiters on the first ones. Returns whether the test is still counting.
    @discardableResult
    func count(_ bytes: Int, received: Bool, index: Int) -> Bool {
        let (waiters, isStopped) = state.withLock { state in
            let hadFirstByte = state.hasFirstByte
            let stopped: Bool
            if received {
                _ = state.received.count(Int64(bytes), stream: index)
                stopped = state.received.isStopped
            } else {
                _ = state.sent.count(Int64(bytes), stream: index)
                stopped = state.sent.isStopped
            }
            let waiters = !hadFirstByte && state.hasFirstByte ? state.takeFirstByteWaiters() : []
            return (waiters, stopped)
        }
        waiters.forEach { $0.resume() }
        return !isStopped
    }

    func loseStream() {
        let waiters = state.withLock { state in
            state.received.loseStream()
            state.sent.loseStream()
            let lost = state.received.hasLostStream || state.sent.hasLostStream
            return lost ? state.takeFirstByteWaiters() : []
        }
        waiters.forEach { $0.resume(throwing: IPerf3Error.connectionClosed) }
    }
}

extension NWEndpoint {
    /// The host part, as people write it: `192.168.1.20`, `fe80::1`.
    var hostDescription: String {
        switch self {
        case let .hostPort(host, _):
            switch host {
            case let .ipv4(address):
                "\(address)"

            case let .ipv6(address):
                "\(address)"

            case let .name(name, _):
                name

            @unknown default:
                "\(host)"
            }

        default:
            "\(self)"
        }
    }
}

extension UDPMark {
    /// What a receiving stream had counted.
    init(_ ledger: UDPReceiveLedger) {
        self.init(bytes: ledger.bytes, packets: ledger.packets, lost: ledger.lost, jitter: ledger.jitter)
    }
}
