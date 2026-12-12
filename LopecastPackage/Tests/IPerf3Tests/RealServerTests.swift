//
//  RealServerTests.swift
//  IPerf3Tests
//
//  Created by Premysl Vlcek on 29.11.2026.
//

import Foundation
import IPerf3
import Testing

/// The host `IPERF3_SERVER` names, if any.
private let realServerHost = ProcessInfo.processInfo.environment["IPERF3_SERVER"]

/// Whole tests against a real iperf3 server, TCP and UDP, which check that it accepts every message the session
/// sends. Off unless `IPERF3_SERVER` names a host with iperf3 servers on ports 5201 to 5204 (this Mac, say):
///
///     for port in 5201 5202 5203 5204; do iperf3 -s -p $port & done
///     TEST_RUNNER_IPERF3_SERVER=127.0.0.1 xcodebuild test … -only-testing:IPerf3Tests/RealServerTests
///
/// Each direction of each protocol has its own server, since the tests run at the same time: after a test, iperf3
/// closes its port and opens it again, and a test that connects in between is refused.
@Suite(
    .enabled(if: realServerHost != nil, "Set IPERF3_SERVER to run against a real iperf3 server"),
    .timeLimit(.minutes(1))
)
struct RealServerTests {
    @Test(arguments: [(TestParameters.Direction.download, UInt16(5201)), (.upload, 5202)])
    func aRealServerTakesTheWholeTest(direction: TestParameters.Direction, port: UInt16) async throws {
        let session = try ClientSession(
            host: #require(realServerHost),
            port: port,
            parameters: TestParameters(
                direction: direction,
                parallelStreams: 3,
                durationSeconds: 10,
                clientVersion: "test"
            )
        )

        try await session.start()
        try await session.waitForFirstByte()
        let results = try await session.finish()

        // The server only sends its results after it accepted the client's.
        #expect(results.streams.map(\.id) == [1, 3, 4])
    }

    /// UDP in both directions: the server takes the handshake, the datagrams and the results, and reports its side.
    @Test(arguments: [(TestParameters.Direction.download, UInt16(5203)), (.upload, 5204)])
    func aRealServerTakesAUDPTest(direction: TestParameters.Direction, port: UInt16) async throws {
        let session = try ClientSession(
            host: #require(realServerHost),
            port: port,
            parameters: TestParameters(
                transport: .udp(bitsPerSecond: TestParameters.defaultUDPBitsPerSecond),
                direction: direction,
                parallelStreams: 1,
                durationSeconds: 10,
                blockSize: TestParameters.defaultDatagramSize,
                clientVersion: "test"
            )
        )

        try await session.start()
        try await session.waitForFirstByte()
        let results = try await session.finish()

        // As the receiver of an upload the server counted datagrams; as the sender of a download it reports them.
        #expect(try #require(results.streams.first).packets > 0)
    }
}
