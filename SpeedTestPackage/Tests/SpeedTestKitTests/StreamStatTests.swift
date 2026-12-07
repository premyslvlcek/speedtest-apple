//
//  StreamStatTests.swift
//  SpeedTestKitTests
//
//  Created by Premysl Vlcek on 07.12.2026.
//

import IPerf3
import SpeedTestKit
import Testing

/// The server's per-stream results, as the details show them.
struct StreamStatTests {
    /// 12.5 MB in 2 s is 50 Mbps. A sender that counted retransmits gives each stream's count.
    @Test func aSenderThatCountsRetransmitsGivesThemPerStream() {
        let results = Self.results(senderHasRetransmits: 1, streams: [
            StreamResult(id: 1, bytes: 12_500_000, retransmits: 4, startTime: 0, endTime: 2),
            StreamResult(id: 3, bytes: 25_000_000, retransmits: 0, startTime: 0, endTime: 2)
        ])

        #expect(StreamStat.stats(from: results) == [
            StreamStat(mbps: 50, retransmits: 4),
            StreamStat(mbps: 100, retransmits: 0)
        ])
    }

    /// The server received (the upload): its retransmit field means nothing, so none is shown.
    @Test func aReceiverHasNoRetransmits() {
        let results = Self.results(senderHasRetransmits: -1, streams: [
            StreamResult(id: 1, bytes: 12_500_000, retransmits: 0, startTime: 0, endTime: 2)
        ])

        #expect(StreamStat.stats(from: results) == [StreamStat(mbps: 50, retransmits: nil)])
    }

    @Test func aStreamWithNoTimeIsZeroNotADivisionByZero() {
        let results = Self.results(senderHasRetransmits: 1, streams: [
            StreamResult(id: 1, bytes: 1000, retransmits: 0, startTime: 1, endTime: 1)
        ])

        #expect(StreamStat.stats(from: results) == [StreamStat(mbps: 0, retransmits: 0)])
    }

    private static func results(senderHasRetransmits: Int, streams: [StreamResult]) -> TestResults {
        TestResults(
            cpuUtilTotal: 0,
            cpuUtilUser: 0,
            cpuUtilSystem: 0,
            senderHasRetransmits: senderHasRetransmits,
            streams: streams
        )
    }
}
