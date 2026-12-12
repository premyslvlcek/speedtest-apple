//
//  FakeClient.swift
//  IPerf3Tests
//
//  Created by Premysl Vlcek on 11.12.2026.
//

import Foundation
@testable import IPerf3

/// The client's side of a test against `IPerf3Listener` on the loopback interface, step by step as each test
/// scripts it. The mirror of `FakeServer`.
struct FakeClient: Sendable {
    let port: UInt16
    let cookie = Cookie.random()

    /// Opens a connection to the listener and sends the cookie, as iperf3's client starts every connection.
    func connect() async throws -> Connection {
        let connection = Connection(host: "127.0.0.1", port: port, noDelay: true)
        try await connection.open()
        try await connection.send(cookie.bytes)
        return connection
    }

    /// Sends the parameters iperf3's own client sent in a capture (`Fixture`) once the server asks, then opens the
    /// data connections when it says so. Returns them once the server says the test is running.
    func start(on control: Connection, parameters fixture: String, streams: Int) async throws -> [Connection] {
        try await sendParameters(fixture, on: control)
        try await control.expect(.createStreams)
        var opened: [Connection] = []
        for _ in 0 ..< streams {
            try await opened.append(connect())
        }
        try await control.expect(.testStart)
        try await control.expect(.testRunning)
        return opened
    }

    /// A UDP test's start: the parameters, then the one UDP stream, connected with iperf3's handshake once the server
    /// asks for streams. Returns it once the server says the test is running.
    func startUDP(on control: Connection, parameters fixture: String) async throws -> Connection {
        try await sendParameters(fixture, on: control)
        try await control.expect(.createStreams)
        let stream = try await handshake()
        try await control.expect(.testStart)
        try await control.expect(.testRunning)
        return stream
    }

    /// Opens a UDP flow to the listener's port and sends iperf3's handshake; fails unless the reply comes back.
    func handshake() async throws -> Connection {
        let stream = Connection(udpHost: "127.0.0.1", port: port)
        try await stream.open()
        stream.connection.send(content: UDPHandshake.connect, completion: .idempotent)
        guard try await stream.receiveDatagram() == UDPHandshake.reply else {
            throw IPerf3Error.udpNoReply
        }
        return stream
    }

    func sendParameters(_ fixture: String, on control: Connection) async throws {
        try await control.expect(.parameterExchange)
        try await control.send(JSONFrame.encode(Fixture.data(fixture)))
    }

    /// Ends the test as iperf3's client does and returns the server's results.
    func finish(on control: Connection, sending results: TestResults) async throws -> TestResults {
        try await control.send(.testEnd)
        try await control.expect(.exchangeResults)
        try await control.sendFrame(results)
        let theirs = try await JSONDecoder().decode(TestResults.self, from: control.receiveFrame())
        try await control.expect(.displayResults)
        try await control.send(.done)
        return theirs
    }
}

extension Connection {
    /// Reads the next state byte and fails the test unless it's `expected`.
    func expect(_ expected: ProtocolState) async throws {
        let next = try await receiveState()
        guard next == expected else {
            throw IPerf3Error.unexpectedState(next.byte)
        }
    }
}

extension IPerf3Listener {
    /// The next session a client started. Fails on the test's time limit if none comes.
    func nextSession() async throws -> ServerSession {
        for await event in events {
            if case let .test(session) = event {
                return session
            }
        }
        throw CancellationError()
    }
}
