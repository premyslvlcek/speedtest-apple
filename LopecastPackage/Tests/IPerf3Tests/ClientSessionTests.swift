//
//  ClientSessionTests.swift
//  IPerf3Tests
//
//  Created by Premysl Vlcek on 29.11.2026.
//

import Darwin
import Foundation
@testable import IPerf3
import Testing

/// The session against `FakeServer` on the loopback interface. The messages' encoding is pinned by the codec tests;
/// these check the order of the conversation, the data connections and the ways a test ends.
@Suite(.timeLimit(.minutes(1))) struct ClientSessionTests {
    @Test func aDownloadRunsTheWholeConversation() async throws {
        let server = try await FakeServer.start()
        defer { server.stop() }
        let cookie = Cookie.random()
        let session = ClientSession(host: "127.0.0.1", port: server.port, parameters: .test(.download), cookie: cookie)

        async let served = serveDownload(on: server)
        try await session.start()
        try await session.waitForFirstByte()
        let results = try await session.finish()
        let (conversation, end) = try await served

        #expect(conversation.cookies == Array(repeating: cookie.bytes, count: 3))
        #expect(conversation.parameters == ReceivedParameters(parallel: 2, reverse: true))
        #expect(end.end == .testEnd)
        #expect(end.last == .done)
        // Only the first data connection carried bytes: they must be reported under its id, the second one's zero.
        #expect(end.results.streams.map(\.id) == [1, 3])
        #expect(try #require(end.results.streams.first).bytes > 0)
        #expect(end.results.streams.last?.bytes == 0)
        #expect(results == FakeServer.results(streams: 2))
    }

    @Test func anUploadSendsOnEveryDataConnection() async throws {
        let server = try await FakeServer.start()
        defer { server.stop() }
        let session = ClientSession(host: "127.0.0.1", port: server.port, parameters: .test(.upload))

        async let served = serveUpload(on: server)
        try await session.start()
        try await session.waitForFirstByte()
        _ = try await session.finish()
        let conversation = try await served

        // The server returning at all means every data connection carried bytes.
        #expect(conversation.parameters == ReceivedParameters(parallel: 2, reverse: nil))
    }

    @Test func aBusyServerIsReported() async throws {
        let server = try await FakeServer.start()
        defer { server.stop() }
        let session = ClientSession(host: "127.0.0.1", port: server.port, parameters: .test(.download))

        async let served: Void = refuseAsBusy(on: server)
        await #expect(throws: IPerf3Error.serverBusy) {
            try await session.start()
        }
        try await served
    }

    @Test func aServerErrorCarriesItsNumbers() async throws {
        let server = try await FakeServer.start()
        defer { server.stop() }
        let session = ClientSession(host: "127.0.0.1", port: server.port, parameters: .test(.download))

        async let served: Void = rejectTheParameters(on: server)
        await #expect(throws: IPerf3Error.serverError(code: 7, systemError: 0)) {
            try await session.start()
        }
        try await served
    }

    @Test func cancellingARunningTestTellsTheServer() async throws {
        let server = try await FakeServer.start()
        defer { server.stop() }
        let session = ClientSession(host: "127.0.0.1", port: server.port, parameters: .test(.download))

        async let served = waitForTheNextState(on: server)
        try await session.start()
        session.cancel()
        let next = try await served

        #expect(next == .clientTerminate)
        await #expect(throws: CancellationError.self) {
            try await session.finish()
        }
    }

    @Test func aDataConnectionTheServerClosesEndsTheTest() async throws {
        let server = try await FakeServer.start()
        defer { server.stop() }
        let session = ClientSession(host: "127.0.0.1", port: server.port, parameters: .test(.download))

        async let served = waitForTheNextState(on: server, closingTheFirstStream: true)
        try await session.start()
        await #expect(throws: IPerf3Error.connectionClosed) {
            try await session.waitForFirstByte()
        }
        #expect(!session.isAlive)

        session.cancel()
        _ = try await served
    }

    @Test func aRefusedConnectionFailsAtOnce() async throws {
        // `NWConnection` would wait for the network to change instead of failing, and the test would hang.
        let session = try ClientSession(host: "127.0.0.1", port: closedPort(), parameters: .test(.download))

        let error = await #expect(throws: (any Error).self) {
            try await session.start()
        }

        #expect(!(error is CancellationError))
    }
}

// MARK: - The server's side of each test

private extension ClientSessionTests {
    /// Writes to the first data connection only, then ends the test when the client does.
    func serveDownload(
        on server: FakeServer
    ) async throws -> (Conversation, (end: ProtocolState, results: TestResults, last: ProtocolState)) {
        let conversation = try await Conversation.start(on: server, streams: 2)
        defer { conversation.close() }
        try await #require(conversation.streams.first).send(Data(count: 64 * 1024))
        return try await (conversation, conversation.end())
    }

    /// Reads from every data connection, then ends the test when the client does.
    func serveUpload(on server: FakeServer) async throws -> Conversation {
        let conversation = try await Conversation.start(on: server, streams: 2)
        defer { conversation.close() }
        for stream in conversation.streams {
            _ = try await stream.receive(exactly: 1)
        }
        _ = try await conversation.end()
        return conversation
    }

    func refuseAsBusy(on server: FakeServer) async throws {
        let control = try await server.accept()
        defer { control.cancel() }
        _ = try await control.receive(exactly: Cookie.length)
        try await control.send(.accessDenied)
    }

    /// Answers the parameters with `SERVER_ERROR` 7 (`IEBLOCKSIZE`), errno 0, as iperf3 did in the capture.
    func rejectTheParameters(on server: FakeServer) async throws {
        let control = try await server.accept()
        defer { control.cancel() }
        _ = try await control.receive(exactly: Cookie.length)
        try await control.send(.parameterExchange)
        _ = try await control.receiveFrame()
        try await control.send(Data([ProtocolState.serverError.byte, 0, 0, 0, 7, 0, 0, 0, 0]))
    }

    /// Starts the test and returns the next state byte the client sends.
    func waitForTheNextState(on server: FakeServer, closingTheFirstStream: Bool = false) async throws -> ProtocolState {
        let conversation = try await Conversation.start(on: server, streams: 2)
        defer { conversation.close() }
        if closingTheFirstStream {
            try #require(conversation.streams.first).cancel()
        }
        return try await conversation.control.receiveState()
    }
}

private extension TestParameters {
    static func test(_ direction: Direction) -> TestParameters {
        TestParameters(direction: direction, parallelStreams: 2, durationSeconds: 10, clientVersion: "test")
    }
}

/// A port of 127.0.0.1 that nothing listens on, so connecting to it is refused: the system picks a free one for a
/// socket that's closed right away. (A socket that stays bound without listening doesn't refuse on macOS: the
/// connection attempt is dropped and runs into a timeout.)
private func closedPort() throws -> UInt16 {
    let descriptor = socket(AF_INET, SOCK_STREAM, 0)
    try #require(descriptor >= 0)
    defer { close(descriptor) }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let bound = withUnsafeMutablePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
            bind(descriptor, address, length) == 0 && getsockname(descriptor, address, &length) == 0
        }
    }
    try #require(bound)
    return UInt16(bigEndian: address.sin_port)
}
