//
//  UDPServerReportTests.swift
//  IPerf3Tests
//
//  Created by Premysl Vlcek on 12.12.2026.
//

@testable import IPerf3
import Testing

@Suite struct UDPServerReportTests {
    /// One second of 94 datagrams of 1405 bytes, one lost.
    static let firstSecond = UDPMark(bytes: 132_096, packets: 94, lost: 1, jitter: 0.000018)
    static let total = UDPMark(bytes: 264_192, packets: 188, lost: 1, jitter: 0.000023)

    /// The same columns as iperf3's own server writes (`report_bw_udp_format`), so its client and this app read it.
    @Test func aReceiversSecondReadsLikeIPerf3sLine() {
        let text = UDPServerReport.text(
            streams: [Self.stream(marks: [Self.firstSecond])],
            end: 2,
            isReceiver: true
        )

        let lines = text.split(separator: "\n").map(String.init)
        #expect(lines[1] == "[  1]   0.00-1.00   sec   129 KBytes  1.06 Mbits/sec  0.018 ms  1/94 (1.1%)  ")
        #expect(lines.last == "[  1]   0.00-2.00   sec   258 KBytes  1.06 Mbits/sec  0.023 ms  1/188 (0.53%)  receiver")
    }

    @Test func aSendersSecondHasNoJitterOrLoss() {
        let text = UDPServerReport.text(streams: [Self.stream(marks: [Self.firstSecond])], end: 2, isReceiver: false)

        let lines = text.split(separator: "\n").map(String.init)
        #expect(lines[1] == "[  1]   0.00-1.00   sec   129 KBytes  1.06 Mbits/sec  94  ")
        #expect(lines.last?.hasSuffix("188  sender") == true)
    }

    /// Like iperf3, a last stretch under a tenth of a second isn't a line of its own; the totals still count it.
    @Test func aShortLastStretchIsLeftToTheTotals() {
        let text = UDPServerReport.text(
            streams: [Self.stream(marks: [Self.firstSecond, Self.firstSecond])],
            end: 2.05,
            isReceiver: true
        )

        #expect(UDPInterval.intervals(fromServerOutput: text).map(\.end) == [1, 2])
        #expect(text.contains("0.00-2.05"))
    }

    /// A second without a datagram still gets its mark: what had been counted before it.
    @Test func aQuietSecondRepeatsTheLastMark() {
        var seconds = UDPSecondMarks()

        seconds.pass(2.5, counted: Self.firstSecond)

        #expect(seconds.marks == [Self.firstSecond, Self.firstSecond])
    }

    private static func stream(marks: [UDPMark]) -> UDPServerReport.Stream {
        var seconds = UDPSecondMarks()
        for (index, mark) in marks.enumerated() {
            seconds.pass(Double(index + 1), counted: mark)
        }
        return UDPServerReport.Stream(id: 1, seconds: seconds, total: total)
    }
}
