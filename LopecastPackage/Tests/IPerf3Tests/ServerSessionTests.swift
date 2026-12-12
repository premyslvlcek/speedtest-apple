//
//  ServerSessionTests.swift
//  IPerf3Tests
//
//  Created by Premysl Vlcek on 11.12.2026.
//

import Foundation
@testable import IPerf3
import Testing

/// The listener and the session against `FakeClient` on the loopback interface, which sends the parameters iperf3's
/// own client sent in the captures. The messages' encoding is pinned by the codec tests, and the whole conversation
/// with iperf3's client by `RealClientTests`; these check the routing of connections and the ways a test ends.
@Suite(.timeLimit(.minutes(1))) struct ServerSessionTests {
    @Test func whatTheClientSendsIsCountedOnTheStreamItCameOn() async throws {
        let (listener, client) = try await listening()
        defer { listener.stop() }

        let control = try await client.connect()
        let session = try await listener.nextSession()
        async let served = session.run()
        let streams = try await client.start(on: control, parameters: "upload-parameters", streams: 3)
        try await streams[0].send(Data(count: 64 * 1024))
        try await session.waitForFirstByte()
        let ours = TestResults.measured(streamBytes: [65536, 0, 0], endTime: 1, isSender: true)
        let theirs = try await client.finish(on: control, sending: ours)
        let test = try await served

        #expect(test.request.direction == .clientSends)
        #expect(test.receivedBytes.count == 3)
        #expect(test.receivedBytes[0] > 0)
        #expect(test.receivedBytes[1 ... 2] == [0, 0])
        #expect(test.sentBytes.isEmpty)
        #expect(test.clientResults == ours)
        #expect(theirs.streams.map(\.id) == [1, 3, 4])
        #expect(theirs.streams.map(\.bytes) == test.receivedBytes)
    }

    @Test func inReverseTheServerSendsOnEveryStream() async throws {
        let (listener, client) = try await listening()
        defer { listener.stop() }

        let control = try await client.connect()
        let session = try await listener.nextSession()
        async let served = session.run()
        let streams = try await client.start(on: control, parameters: "reverse-parameters", streams: 3)
        for stream in streams {
            _ = try await stream.receive(exactly: 1)
        }
        let ours = TestResults.measured(streamBytes: [1, 1, 1], endTime: 1, isSender: false)
        _ = try await client.finish(on: control, sending: ours)
        let test = try await served

        #expect(test.receivedBytes.isEmpty)
        #expect(test.sentBytes.count == 3)
        #expect(test.sentBytes.allSatisfy { $0 > 0 })
    }

    @Test func bidirectionallyTheFirstHalfOfTheStreamsComeInAndTheSecondHalfGoOut() async throws {
        let (listener, client) = try await listening()
        defer { listener.stop() }

        let control = try await client.connect()
        let session = try await listener.nextSession()
        async let served = session.run()
        let streams = try await client.start(on: control, parameters: "bidir-parameters", streams: 4)
        for stream in streams[2...] {
            _ = try await stream.receive(exactly: 1)
        }
        let ours = TestResults.measured(streamBytes: [0, 0, 1, 1], endTime: 1, isSender: true)
        let theirs = try await client.finish(on: control, sending: ours)
        let test = try await served

        #expect(test.receivedBytes.count == 2)
        #expect(test.sentBytes.count == 2)
        #expect(test.sentBytes.allSatisfy { $0 > 0 })
        #expect(theirs.streams.map(\.id) == [1, 3, 4, 5])
        #expect(theirs.streams.map(\.bytes) == test.receivedBytes + test.sentBytes)
    }

    /// A UDP client's datagrams are counted by iperf3's rules (a gap is lost), reported in the exchange with the
    /// text report it asked for, and kept as the test's UDP totals.
    @Test func aUDPClientsDatagramsAreCountedWithTheirLoss() async throws {
        let (listener, client) = try await listening()
        defer { listener.stop() }

        let control = try await client.connect()
        let session = try await listener.nextSession()
        async let served = session.run()
        let stream = try await client.startUDP(on: control, parameters: "udp-server-output-parameters")
        // Datagram 3 never comes.
        for sequence: UInt32 in [1, 2, 4] {
            var datagram = Data(count: 1400)
            UDPDatagramHeader(sentAt: .zero, sequence: sequence).write(into: &datagram)
            stream.connection.send(content: datagram, completion: .idempotent)
        }
        while session.receivedBytes < 3 * 1400 {
            await Task.yield()
        }
        let ours = TestResults.measuredUDP(sent: (bytes: 4200, packets: 4), endTime: 1)
        let theirs = try await client.finish(on: control, sending: ours)
        let test = try await served

        #expect(test.udp?.packets == 4)
        #expect(test.udp?.lost == 1)
        #expect(theirs.streams.map(\.errors) == [1])
        #expect(theirs.serverOutputText?.contains("1/4 (25%)  receiver") == true)
    }

    /// In reverse the server numbers and paces its own datagrams; the test keeps what the client counted.
    @Test func inReverseTheServerSendsNumberedDatagrams() async throws {
        let (listener, client) = try await listening()
        defer { listener.stop() }

        let control = try await client.connect()
        let session = try await listener.nextSession()
        async let served = session.run()
        let stream = try await client.startUDP(on: control, parameters: "udp-reverse-parameters")
        var sequences: [UInt32] = []
        for _ in 0 ..< 2 {
            let datagram = try await stream.receiveDatagram()
            try sequences.append(#require(UDPDatagramHeader(datagram: datagram)).sequence)
        }
        var ledger = UDPReceiveLedger()
        ledger.record(UDPDatagramHeader(sentAt: .zero, sequence: 2), size: 1400, arrivedAt: 0)
        _ = try await client.finish(on: control, sending: .measuredUDP(received: ledger, endTime: 1))
        let test = try await served

        #expect(sequences == [1, 2])
        #expect(test.udp == UDPTotals(jitter: 0, lost: 1, packets: 2))
    }

    /// A handshake sent again (its reply was lost) gets the reply again, on the same stream.
    @Test func aRepeatedHandshakeIsAnsweredAgain() async throws {
        let (listener, client) = try await listening()
        defer { listener.stop() }

        let control = try await client.connect()
        let session = try await listener.nextSession()
        async let served = session.run()
        try await client.sendParameters("udp-upload-parameters", on: control)
        try await control.expect(.createStreams)
        let stream = try await client.handshake()
        stream.connection.send(content: UDPHandshake.connect, completion: .idempotent)
        let again = try await stream.receiveDatagram()
        session.cancel()
        _ = try? await served

        #expect(again == UDPHandshake.reply)
    }

    @Test func aSecondClientIsToldTheServerIsBusy() async throws {
        let (listener, client) = try await listening()
        defer { listener.stop() }
        let first = try await client.connect()
        defer { first.cancel() }
        let session = try await listener.nextSession()
        async let served = session.run()

        let second = try await FakeClient(port: client.port).connect()
        defer { second.cancel() }

        #expect(try await second.receiveState() == .accessDenied)
        await #expect(throws: IPerf3Error.connectionClosed) {
            try await second.receive(exactly: 1)
        }
        session.cancel()
        _ = try? await served
    }

    @Test func aRequestTheServerDoesNotRunIsRefusedWithItsErrorNumber() async throws {
        let (listener, client) = try await listening()
        defer { listener.stop() }

        let control = try await client.connect()
        let session = try await listener.nextSession()
        async let served = session.run()
        // iperf3's own UDP test over loopback: 16 KB datagrams, more than the server takes.
        try await client.sendParameters("udp-parameters", on: control)
        try await control.expect(.serverError)
        let payload = try await control.receive(exactly: IPerf3Error.serverErrorPayloadLength)

        #expect(payload == IPerf3Error.serverErrorPayload(code: ErrorNumber.udpBlockSize))
        do {
            _ = try await served
            Issue.record("The server ran a test with 16 KB datagrams")
        } catch {
            #expect(error as? IPerf3Error == .requestRefused(code: ErrorNumber.udpBlockSize))
        }
    }

    @Test func aClientThatGivesUpEndsTheTest() async throws {
        let (listener, client) = try await listening()
        defer { listener.stop() }

        let control = try await client.connect()
        let session = try await listener.nextSession()
        async let served = session.run()
        let streams = try await client.start(on: control, parameters: "upload-parameters", streams: 3)
        defer { streams.forEach { $0.cancel() } }
        try await control.send(.clientTerminate)

        do {
            _ = try await served
            Issue.record("The test ended normally")
        } catch {
            #expect(error as? IPerf3Error == .clientTerminated)
        }
    }

    @Test func cancellingARunningTestTellsTheClient() async throws {
        let (listener, client) = try await listening()
        defer { listener.stop() }

        let control = try await client.connect()
        let session = try await listener.nextSession()
        async let served = session.run()
        let streams = try await client.start(on: control, parameters: "upload-parameters", streams: 3)
        defer { streams.forEach { $0.cancel() } }
        session.cancel()

        #expect(try await control.receiveState() == .serverTerminate)
        // The client sent nothing, so a waiter for the first byte is told the test was cancelled.
        await #expect(throws: CancellationError.self) {
            try await session.waitForFirstByte()
        }
        do {
            _ = try await served
            Issue.record("The test ended normally")
        } catch {
            #expect(error is CancellationError)
        }
    }

    @Test func afterATestEndsTheNextClientIsServed() async throws {
        let (listener, client) = try await listening()
        defer { listener.stop() }

        for _ in 0 ..< 2 {
            let control = try await FakeClient(port: client.port).connect()
            defer { control.cancel() }
            let session = try await listener.nextSession()
            async let served = session.run()
            try await client.sendParameters("udp-parameters", on: control)
            _ = try? await served
        }
    }
}

private extension ServerSessionTests {
    func listening() async throws -> (IPerf3Listener, FakeClient) {
        let listener = try IPerf3Listener(port: 0, loopbackOnly: true)
        let port = try await listener.start()
        return (listener, FakeClient(port: port))
    }
}
