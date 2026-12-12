//
//  ClientRequestTests.swift
//  IPerf3Tests
//
//  Created by Premysl Vlcek on 11.12.2026.
//

import Foundation
import IPerf3
import Testing

@Suite struct ClientRequestTests {
    @Test(arguments: [
        ("upload-parameters", ClientRequest(parallelStreams: 3, durationSeconds: 1)),
        ("reverse-parameters", ClientRequest(direction: .serverSends, parallelStreams: 3, durationSeconds: 1)),
        ("bidir-parameters", ClientRequest(direction: .both, parallelStreams: 2, durationSeconds: 1)),
        ("udp-parameters", ClientRequest(
            isTCP: false, isUDP: true, durationSeconds: 1, blockSize: 16332, bitsPerSecond: 1_048_576
        )),
        ("bytes-parameters", ClientRequest(durationSeconds: 0, byteLimit: 1_048_576)),
        ("options-parameters", ClientRequest(
            durationSeconds: 1, omitSeconds: 1, bitsPerSecond: 100_000_000, asksForServerOutput: true
        ))
    ])
    func readsWhatIPerf3sOwnClientSends(fixture: String, expected: ClientRequest) throws {
        let request = try JSONDecoder().decode(ClientRequest.self, from: Fixture.data(fixture))

        #expect(request == expected)
    }

    @Test func aMissingKeyReadsAsIPerf3sDefault() throws {
        let request = try JSONDecoder().decode(ClientRequest.self, from: Data(#"{"tcp":true}"#.utf8))

        #expect(request == ClientRequest())
    }

    /// iperf3 writes this flag as 1, not `true`.
    @Test func sixtyFourBitCountersAreRead() throws {
        let json = Data(#"{"udp":true,"udp_counters_64bit":1}"#.utf8)

        #expect(try JSONDecoder().decode(ClientRequest.self, from: json).hasUDP64BitCounters)
    }

    @Test func aBidirectionalTestOpensTwiceTheStreams() throws {
        let request = try JSONDecoder().decode(ClientRequest.self, from: Fixture.data("bidir-parameters"))

        #expect(request.dataConnectionCount == 4)
    }
}
