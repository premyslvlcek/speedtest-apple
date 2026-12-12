//
//  UDPIntervalTests.swift
//  IPerf3Tests
//
//  Created by Premysl Vlcek on 12.12.2026.
//

import Foundation
import IPerf3
import Testing

@Suite struct UDPIntervalTests {
    /// The report iperf 3.22.1's server sent with its results: two 1 s intervals, then the summary, which isn't one.
    @Test func aServersReportReadsAsItsIntervals() throws {
        let results = try JSONDecoder().decode(TestResults.self, from: Fixture.data("udp-server-output-results"))
        let text = try #require(results.serverOutputText)

        #expect(UDPInterval.intervals(fromServerOutput: text) == [
            UDPInterval(start: 0, end: 1.01, lost: 0, packets: 94, jitterMilliseconds: 0.018),
            UDPInterval(start: 1.01, end: 2, lost: 0, packets: 94, jitterMilliseconds: 0.023)
        ])
    }

    @Test func aLineWithLossReadsItsCounts() {
        let line = "[  5]   2.00-3.00   sec   112 KBytes   918 Kbits/sec  1.250 ms  12/94 (13%)  "

        #expect(UDPInterval.intervals(fromServerOutput: line) == [
            UDPInterval(start: 2, end: 3, lost: 12, packets: 94, jitterMilliseconds: 1.25)
        ])
    }

    /// A TCP report has no jitter or datagram columns: nothing reads as a UDP interval.
    @Test func aTCPReportHasNoIntervals() {
        let line = "[  5]   0.00-1.00   sec   112 MBytes   940 Mbits/sec    0   1.02 MBytes"

        #expect(UDPInterval.intervals(fromServerOutput: line).isEmpty)
    }
}
