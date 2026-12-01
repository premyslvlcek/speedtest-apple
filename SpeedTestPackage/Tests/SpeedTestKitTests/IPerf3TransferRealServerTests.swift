//
//  IPerf3TransferRealServerTests.swift
//  SpeedTestKitTests
//
//  Created by Premysl Vlcek on 01.12.2026.
//

import Dependencies
import Foundation
import Testing

@testable import SpeedTestKit

/// The host `IPERF3_SERVER` names, if any.
private let realServerHost = ProcessInfo.processInfo.environment["IPERF3_SERVER"]

/// A download and then at once an upload against one real iperf3 server, as a run does. iperf3 closes its port after
/// the download and opens it again, so the upload is refused at first and has to retry. Off unless `IPERF3_SERVER`
/// names a host with an iperf3 server on port 5201 (this Mac, say):
///
///     iperf3 -s &
///     TEST_RUNNER_IPERF3_SERVER=127.0.0.1 xcodebuild test … -only-testing:SpeedTestKitTests/IPerf3TransferRealServerTests
@Suite(
    .enabled(if: realServerHost != nil, "Set IPERF3_SERVER to run against a real iperf3 server"),
    .timeLimit(.minutes(1))
)
struct IPerf3TransferRealServerTests {
    @Test func anUploadRightAfterADownloadGetsThrough() async throws {
        let host = try #require(realServerHost)
        let server = try Server(
            url: #require(URL(string: "iperf3://\(host):5201")),
            host: host,
            coordinate: Coordinate(latitude: 0, longitude: 0),
            provider: "iperf3",
            city: host
        )
        let service = withDependencies {
            $0.continuousClock = ContinuousClock()
        } operation: {
            TransferService.iperf3
        }

        for direction in [TransferDirection.download, .upload] {
            let handle = service.start(server, direction, TransferToken(value: ""), TransferConfiguration())
            try await handle.firstByte()
            #expect(handle.totalBytes() > 0, "\(direction)")
            await handle.finish()
            handle.cancel()
        }
    }
}
