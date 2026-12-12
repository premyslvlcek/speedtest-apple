//
//  UDPDatagramTests.swift
//  IPerf3Tests
//
//  Created by Premysl Vlcek on 12.12.2026.
//

import Foundation
import IPerf3
import Testing

@Suite struct UDPDatagramTests {
    /// The first datagram iperf 3.22.1's client sent in `iperf3 -c 127.0.0.1 -u -t 1 -l 1400`.
    static let captured = (try? Fixture.data("udp-datagram", extension: "bin")) ?? Data()

    @Test func theHeaderReadsIPerf3sDatagram() throws {
        let header = try #require(UDPDatagramHeader(datagram: Self.captured))

        #expect(header == UDPDatagramHeader(seconds: 0x0002_18CA, microseconds: 0x0007_2746, sequence: 1))
    }

    @Test func aHeaderWritesTheBytesIPerf3Does() {
        var datagram = Data(count: Self.captured.count)
        UDPDatagramHeader(sentAt: .seconds(0x0002_18CA) + .microseconds(0x0007_2746), sequence: 1)
            .write(into: &datagram)

        #expect(datagram.prefix(UDPDatagramHeader.length) == Self.captured.prefix(UDPDatagramHeader.length))
    }

    @Test func aDatagramShorterThanAHeaderHasNone() {
        #expect(UDPDatagramHeader(datagram: Self.captured.prefix(UDPDatagramHeader.length - 1)) == nil)
    }

    /// iperf3 before 3.17 answers with the number 987654321, written in the server's (little-endian) byte order.
    @Test func anOldServersReplyCounts() {
        let legacy = withUnsafeBytes(of: UInt32(987_654_321).littleEndian) { Data($0) }

        #expect(UDPHandshake.isReply(legacy))
        #expect(!UDPHandshake.isReply(UDPHandshake.connect))
    }
}
