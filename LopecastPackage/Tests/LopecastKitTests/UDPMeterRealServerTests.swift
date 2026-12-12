//
//  UDPMeterRealServerTests.swift
//  LopecastKitTests
//
//  Created by Premysl Vlcek on 12.12.2026.
//

import Dependencies
import Foundation
import Testing

@testable import LopecastKit

/// The host `IPERF3_SERVER` names, if any.
private let realServerHost = ProcessInfo.processInfo.environment["IPERF3_SERVER"]

/// A UDP download and then an upload against one real iperf3 server, as a run does: the download reports its loss
/// every 0.5 s, the upload its loss per second from the server's report. Off unless `IPERF3_SERVER` names a host with
/// an iperf3 server on port 5202 (this Mac, say; 5201 is `IPerf3TransferRealServerTests`', which runs at the same
/// time):
///
///     iperf3 -s -p 5202 &
///     TEST_RUNNER_IPERF3_SERVER=127.0.0.1 xcodebuild test … -only-testing:LopecastKitTests/UDPMeterRealServerTests
@Suite(
    .enabled(if: realServerHost != nil, "Set IPERF3_SERVER to run against a real iperf3 server"),
    .timeLimit(.minutes(1))
)
struct UDPMeterRealServerTests {
    @Test func bothDirectionsReportTheirLoss() async throws {
        let host = try #require(realServerHost)
        let meter = withDependencies {
            $0.continuousClock = ContinuousClock()
        } operation: {
            UDPMeter.live
        }

        var downloadIntervals = 0
        for direction in [TransferDirection.download, .upload] {
            var result: (UDPResult, [UDPLossInterval])?
            for try await event in meter.measure(host, 5202, direction, 1) {
                switch event {
                case .interval:
                    downloadIntervals += 1

                case let .result(total, intervals):
                    result = (total, intervals)
                }
            }
            let (total, intervals) = try #require(result, "\(direction)")

            #expect(total.packets > 0, "\(direction)")
            if direction == .upload {
                // The server's report: one interval per second.
                #expect(intervals.count >= 4, "\(intervals)")
            }
        }
        #expect(downloadIntervals == 10)
    }
}
