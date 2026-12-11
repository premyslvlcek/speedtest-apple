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
        try await client.sendParameters("udp-parameters", on: control)
        try await control.expect(.serverError)
        let payload = try await control.receive(exactly: IPerf3Error.serverErrorPayloadLength)

        #expect(payload == IPerf3Error.serverErrorPayload(code: ErrorNumber.notImplemented))
        do {
            _ = try await served
            Issue.record("The server ran a UDP test")
        } catch {
            #expect(error as? IPerf3Error == .requestRefused(code: ErrorNumber.notImplemented))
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
