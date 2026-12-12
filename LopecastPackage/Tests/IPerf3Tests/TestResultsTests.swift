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

    /// The UDP results have the shape and the counts iperf3's own client sent, as the sender (an upload) and as the
    /// receiver (a download): the server reads each side's packets, jitter and errors from them.
    @Test func theUDPResultsMatchWhatIPerf3sOwnClientSends() throws {
        let sent = try Fixture.object("udp-upload-client-results")
        let received = try Fixture.object("udp-reverse-client-results")
        let receivedStream = try #require((received["streams"] as? [NSDictionary])?.first)
        var ledger = UDPReceiveLedger()
        // Three datagrams, the second one lost: 2 counted, 1 error, 3 packets as iperf3 counts them.
        ledger.record(UDPDatagramHeader(seconds: 0, microseconds: 0, sequence: 1), size: 1400, arrivedAt: 0.01)
        ledger.record(UDPDatagramHeader(seconds: 0, microseconds: 2000, sequence: 3), size: 1400, arrivedAt: 0.012)

        let senderObject = try Self.object(TestResults.measuredUDP(sent: (bytes: 131_600, packets: 94), endTime: 1))
        let receiverObject = try Self.object(TestResults.measuredUDP(received: ledger, endTime: 1))
        let senderStream = try #require((senderObject["streams"] as? [NSDictionary])?.first)
        let receiverStream = try #require((receiverObject["streams"] as? [NSDictionary])?.first)

        #expect(Self.keys(senderObject) == Self.keys(sent))
        #expect(try Self.keys(senderStream) == Self.keys(#require((sent["streams"] as? [NSDictionary])?.first)))
        #expect(senderObject["sender_has_retransmits"] as? Int == sent["sender_has_retransmits"] as? Int)
        #expect(senderStream["packets"] as? Int == 94)
        #expect(Self.keys(receiverStream) == Self.keys(receivedStream))
        #expect(receiverObject["sender_has_retransmits"] as? Int == received["sender_has_retransmits"] as? Int)
        #expect(receiverStream["errors"] as? Int == 1)
        #expect(receiverStream["packets"] as? Int == 3)
        #expect(receiverStream["bytes"] as? Int == 2800)
    }

    private static func object(_ results: TestResults) throws -> NSDictionary {
        try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(results)) as? NSDictionary)
    }

    private static func keys(_ object: NSDictionary) -> Set<String> {
        Set(object.allKeys as? [String] ?? [])
    }
}
