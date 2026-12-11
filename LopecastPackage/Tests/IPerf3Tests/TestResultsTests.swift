//
//  TestResultsTests.swift
//  IPerf3Tests
//
//  Created by Premysl Vlcek on 28.11.2026.
//

import Foundation
import IPerf3
import Testing

@Suite struct TestResultsTests {
    @Test func theServersResultsDecode() throws {
        let results = try JSONDecoder().decode(TestResults.self, from: Fixture.data("reverse-server-results"))

        #expect(results.senderHasRetransmits == 1)
        #expect(results.streams.map(\.id) == [1, 3, 4])
        #expect(results.streams.map(\.bytes) == [2_006_712_320, 1_999_503_360, 1_998_848_000])
        #expect(results.streams[0].retransmits == 0)
        #expect(results.streams[0].endTime == 1.005501)
    }

    @Test func anOlderServersStreamWithoutTheNewerKeysDecodes() throws {
        let json = Data("""
        {"cpu_util_total":1,"cpu_util_user":0.5,"cpu_util_system":0.5,"sender_has_retransmits":0,
         "streams":[{"id":1,"bytes":1000,"retransmits":-1,"jitter":0,"errors":0,"packets":0}]}
        """.utf8)

        let results = try JSONDecoder().decode(TestResults.self, from: json)

        #expect(results.streams == [StreamResult(id: 1, bytes: 1000, retransmits: -1, startTime: 0, endTime: 0)])
    }

    @Test func theClientsResultsHaveEveryKeyAndIdIPerf3sOwnClientSends() throws {
        // The server rejects results with a missing key or an id it didn't give a stream, so the shape must match
        // what iperf3's own client sent in the same download.
        let captured = try Fixture.object("reverse-client-results")
        let capturedStreams = try #require(captured["streams"] as? [NSDictionary])

        let encoded = try JSONEncoder().encode(TestResults.measured(
            streamBytes: [30, 20, 10],
            endTime: 1.004,
            isSender: false
        ))
        let object = try #require(try JSONSerialization.jsonObject(with: encoded) as? NSDictionary)
        let streams = try #require(object["streams"] as? [NSDictionary])

        #expect(Set(object.allKeys as? [String] ?? []) == Set(captured.allKeys as? [String] ?? []))
        #expect(streams.map { Set($0.allKeys as? [String] ?? []) }
            == capturedStreams.map { Set($0.allKeys as? [String] ?? []) })
        #expect(streams.map { $0["id"] as? Int } == capturedStreams.map { $0["id"] as? Int })
        #expect(streams.map { $0["bytes"] as? Int } == [30, 20, 10])
        #expect(object["sender_has_retransmits"] as? Int == captured["sender_has_retransmits"] as? Int)
    }

    @Test func aSenderSaysItHasNoRetransmitCounts() {
        // -1 would make iperf3's client add up the unknown per-stream -1s and print a negative retransmit count.
        let results = TestResults.measured(streamBytes: [30, 20], endTime: 1, isSender: true)

        #expect(results.senderHasRetransmits == 0)
    }
}
