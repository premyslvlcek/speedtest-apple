//
//  ClientSessionUDPTests.swift
//  IPerf3Tests
//
//  Created by Premysl Vlcek on 12.12.2026.
//

import Foundation
@testable import IPerf3
import Testing

/// A UDP test against `FakeServer` and its `FakeUDPPort` on the loopback interface: the handshake on the data
/// socket, the datagrams in each direction and what each side reports. The handshake's tries are pinned in
/// `UDPHandshakeTests`, the counting rules in `UDPReceiveLedgerTests`.
@Suite(.timeLimit(.minutes(1))) struct ClientSessionUDPTests {
    @Test func anUploadSendsNumberedDatagramsAndReportsThem() async throws {
        let server = try await FakeServer.start()
        defer { server.stop() }
        let udp = try await FakeUDPPort.start(port: server.port)
        defer { udp.stop() }
        let session = ClientSession(host: "127.0.0.1", port: server.port, parameters: .udp(.upload))

        async let served = serveUpload(on: server, udp: udp)
        try await session.start()
        try await session.waitForFirstByte()
        // The server reads three before it takes the end; wait for them to be sent without a clock.
        while session.totalBytes < 3 * Int64(TestParameters.defaultDatagramSize) {
            await Task.yield()
        }
        _ = try await session.finish()
        let (sequences, end) = try await served

        #expect(sequences == [1, 2, 3])
        let sent = try #require(end.results.streams.first)
        // Sent at least the three the server read, and reported as the sender.
        #expect(sent.packets >= 3)
        #expect(end.results.senderHasRetransmits == 0)
    }

    @Test func aDownloadCountsWhatArrivedAndWhatDidnt() async throws {
        let server = try await FakeServer.start()
        defer { server.stop() }
        let udp = try await FakeUDPPort.start(port: server.port)
        defer { udp.stop() }
        let session = ClientSession(host: "127.0.0.1", port: server.port, parameters: .udp(.download))

        async let served = serveDownload(on: server, udp: udp, sequences: [1, 2, 4])
        try await session.start()
        try await session.waitForFirstByte()
        // The datagrams arrive on the network's queue; wait for the last one without a clock.
        while session.udpReceived.packets < 4 {
            await Task.yield()
        }
        let results = try await session.finish()
        let end = try await served

        let received = try #require(end.results.streams.first)
        #expect(received.packets == 4)
        #expect(received.errors == 1)
        #expect(end.results.senderHasRetransmits == -1)
        #expect(results == FakeServer.results(streams: 1))
    }
}

// MARK: - The server's side of each test

private extension ClientSessionUDPTests {
    /// Runs the control conversation up to `testRunning`, with the UDP handshake in place of the data connections.
    func start(on server: FakeServer, udp: FakeUDPPort) async throws -> (Conversation, Connection) {
        let control = try await server.accept()
        _ = try await control.receive(exactly: Cookie.length)
        try await control.send(.parameterExchange)
        let parameters = try await JSONDecoder().decode(ReceivedParameters.self, from: control.receiveFrame())
        try await control.send(.createStreams)
        let stream = try await udp.accept()
        #expect(try await stream.receiveDatagram() == UDPHandshake.connect)
        try await stream.send(UDPHandshake.reply)
        try await control.send(.testStart)
        try await control.send(.testRunning)
        return (Conversation(control: control, streams: [], cookies: [], parameters: parameters), stream)
    }

    /// Reads three datagrams, then ends the test.
    func serveUpload(
        on server: FakeServer,
        udp: FakeUDPPort
    ) async throws -> ([UInt32], (end: ProtocolState, results: TestResults, last: ProtocolState)) {
        let (conversation, stream) = try await start(on: server, udp: udp)
        defer {
            stream.cancel()
            conversation.close()
        }
        var sequences: [UInt32] = []
        for _ in 0 ..< 3 {
            try await sequences.append(#require(UDPDatagramHeader(datagram: stream.receiveDatagram())).sequence)
        }
        return try await (sequences, conversation.end())
    }

    /// Sends datagrams with these numbers, then ends the test when the client does.
    func serveDownload(
        on server: FakeServer,
        udp: FakeUDPPort,
        sequences: [UInt32]
    ) async throws -> (end: ProtocolState, results: TestResults, last: ProtocolState) {
        let (conversation, stream) = try await start(on: server, udp: udp)
        defer {
            stream.cancel()
            conversation.close()
        }
        for sequence in sequences {
            var datagram = Data(count: 1400)
            UDPDatagramHeader(sentAt: .zero, sequence: sequence).write(into: &datagram)
            try await stream.send(datagram)
        }
        return try await conversation.end(streams: 1)
    }
}

private extension TestParameters {
    static func udp(_ direction: Direction) -> TestParameters {
        TestParameters(
            transport: .udp(bitsPerSecond: 10_000_000),
            direction: direction,
            parallelStreams: 1,
            durationSeconds: 10,
            blockSize: TestParameters.defaultDatagramSize,
            clientVersion: "test"
        )
    }
}
