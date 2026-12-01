//
//  FakeServer.swift
//  IPerf3Tests
//
//  Created by Premysl Vlcek on 29.11.2026.
//

import Foundation
@testable import IPerf3
import Network
import os
import Testing

/// A listener on the loopback interface that plays the server's side of the conversation as each test scripts it.
/// No network is needed.
final class FakeServer: Sendable {
    /// The results it sends back: one stream per data connection, ids as iperf3 gives them.
    static func results(streams: Int) -> TestResults {
        TestResults(
            cpuUtilTotal: 12.5,
            cpuUtilUser: 2.5,
            cpuUtilSystem: 10,
            senderHasRetransmits: 1,
            streams: StreamID.ids(count: streams).map { id in
                StreamResult(id: id, bytes: Int64(id) * 1000, retransmits: id, startTime: 0, endTime: 1)
            }
        )
    }

    /// Connections the client opened that no `accept()` has taken yet, or `accept()` calls waiting for one.
    private struct Inbox: Sendable {
        var connections: [Connection] = []
        var waiters: [CheckedContinuation<Connection, Never>] = []
    }

    let port: UInt16
    private let listener: NWListener
    private let inbox: OSAllocatedUnfairLock<Inbox>

    private init(port: UInt16, listener: NWListener, inbox: OSAllocatedUnfairLock<Inbox>) {
        self.port = port
        self.listener = listener
        self.inbox = inbox
    }

    /// Starts listening on a free port of 127.0.0.1.
    static func start() async throws -> FakeServer {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let inbox = OSAllocatedUnfairLock(initialState: Inbox())
        listener.newConnectionHandler = { connection in
            let connection = Connection(connection)
            let waiter = inbox.withLock { inbox in
                if inbox.waiters.isEmpty {
                    inbox.connections.append(connection)
                    return CheckedContinuation<Connection, Never>?.none
                }
                return inbox.waiters.removeFirst()
            }
            waiter?.resume(returning: connection)
        }

        let port: UInt16 = try await withCheckedThrowingContinuation { ready in
            let once = Once()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    once.run { ready.resume(returning: listener.port?.rawValue ?? 0) }

                case let .failed(error):
                    once.run { ready.resume(throwing: error) }

                default:
                    break
                }
            }
            listener.start(queue: DispatchQueue(label: "IPerf3Tests.FakeServer"))
        }
        return FakeServer(port: port, listener: listener, inbox: inbox)
    }

    /// The next connection the client opened, in order, ready to use. A test that expects one the client never opens
    /// fails on its time limit.
    func accept() async throws -> Connection {
        let connection = await withCheckedContinuation { (continuation: CheckedContinuation<Connection, Never>) in
            let ready = inbox.withLock { inbox in
                if inbox.connections.isEmpty {
                    inbox.waiters.append(continuation)
                    return Connection?.none
                }
                return inbox.connections.removeFirst()
            }
            if let ready {
                continuation.resume(returning: ready)
            }
        }
        try await connection.open()
        return connection
    }

    func stop() {
        listener.cancel()
    }
}

/// The server's side of one test, up to `testRunning`, and what the client said on the way.
struct Conversation: Sendable {
    let control: Connection
    let streams: [Connection]
    /// The cookie on the control connection, then on each data connection.
    let cookies: [Data]
    let parameters: ReceivedParameters

    /// Accepts the client and runs the conversation up to `testRunning`, as iperf3's server does.
    static func start(on server: FakeServer, streams count: Int) async throws -> Conversation {
        let control = try await server.accept()
        var cookies = try await [control.receive(exactly: Cookie.length)]
        try await control.send(.parameterExchange)
        let parameters = try await JSONDecoder().decode(ReceivedParameters.self, from: control.receiveFrame())
        try await control.send(.createStreams)
        var streams: [Connection] = []
        for _ in 0 ..< count {
            let stream = try await server.accept()
            try await cookies.append(stream.receive(exactly: Cookie.length))
            streams.append(stream)
        }
        try await control.send(.testStart)
        try await control.send(.testRunning)
        return Conversation(control: control, streams: streams, cookies: cookies, parameters: parameters)
    }

    /// Waits for the client to end the test and swaps results as iperf3's server does. Returns the state byte that
    /// ended the test, the client's results, and the client's last state byte.
    func end() async throws -> (end: ProtocolState, results: TestResults, last: ProtocolState) {
        let end = try await control.receiveState()
        try await control.send(.exchangeResults)
        let results = try await JSONDecoder().decode(TestResults.self, from: control.receiveFrame())
        try await control.send(JSONFrame.encode(JSONEncoder().encode(FakeServer.results(streams: streams.count))))
        try await control.send(.displayResults)
        let last = try await control.receiveState()
        return (end, results, last)
    }

    func close() {
        streams.forEach { $0.cancel() }
        control.cancel()
    }
}

/// The parameters the session's wiring decides; their encoding is pinned in `TestParametersTests`.
struct ReceivedParameters: Decodable, Sendable, Equatable {
    let parallel: Int
    let reverse: Bool?
}

extension Connection {
    func send(_ state: ProtocolState) async throws {
        try await send(Data([state.byte]))
    }

    func receiveState() async throws -> ProtocolState {
        let byte = try #require(try await receive(exactly: 1).first)
        return try #require(ProtocolState(byte: byte))
    }

    /// Reads one JSON frame and returns its body.
    func receiveFrame() async throws -> Data {
        let length = try await JSONFrame.bodyLength(header: receive(exactly: JSONFrame.headerLength))
        return try await receive(exactly: length)
    }
}

/// Runs a closure at most once, from any thread.
private final class Once: Sendable {
    private let hasRun = OSAllocatedUnfairLock(initialState: false)

    func run(_ body: () -> Void) {
        let isFirst = hasRun.withLock { hasRun in
            defer { hasRun = true }
            return !hasRun
        }
        if isFirst {
            body()
        }
    }
}
