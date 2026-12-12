//
//  TestResults.swift
//  IPerf3
//
//  Created by Premysl Vlcek on 28.11.2026.
//

import Foundation

/// One side's results, swapped as JSON after `exchangeResults`: the client sends its own, then reads the server's.
///
/// The server rejects the client's results unless every key it reads is there (`get_results` in esnet/iperf), and
/// unless each stream's `id` is one of its own (`StreamID.ids(count:)`).
public struct TestResults: Sendable, Equatable {
    public var cpuUtilTotal: Double
    public var cpuUtilUser: Double
    public var cpuUtilSystem: Double
    /// 1 when the sender counted TCP retransmits, 0 when it didn't, -1 when this side wasn't the sender or can't tell.
    public var senderHasRetransmits: Int
    public var streams: [StreamResult]
    /// The server's own report, when the client asked for it (`TestParameters.asksForServerOutput`) and the server
    /// runs without `-J`; nil otherwise.
    public var serverOutputText: String?

    public init(
        cpuUtilTotal: Double,
        cpuUtilUser: Double,
        cpuUtilSystem: Double,
        senderHasRetransmits: Int,
        streams: [StreamResult],
        serverOutputText: String? = nil
    ) {
        self.cpuUtilTotal = cpuUtilTotal
        self.cpuUtilUser = cpuUtilUser
        self.cpuUtilSystem = cpuUtilSystem
        self.senderHasRetransmits = senderHasRetransmits
        self.streams = streams
        self.serverOutputText = serverOutputText
    }
}

public extension TestResults {
    /// This app's results, as the client or the server: the bytes each data connection carried, in the order the
    /// connections were opened. No CPU figures and no retransmit counts, which an app can't read. A side that sent
    /// says so with `sender_has_retransmits` 0, as iperf3 does where it can't read them, so the other side shows no
    /// retransmits column rather than a sum of the unknown -1s; a side that only received sends -1.
    static func measured(streamBytes: [Int64], endTime: Double, isSender: Bool) -> TestResults {
        let streams = zip(StreamID.ids(count: streamBytes.count), streamBytes).map { id, bytes in
            StreamResult(id: id, bytes: bytes, retransmits: -1, startTime: 0, endTime: endTime)
        }
        return TestResults(
            cpuUtilTotal: 0,
            cpuUtilUser: 0,
            cpuUtilSystem: 0,
            senderHasRetransmits: isSender ? 0 : -1,
            streams: streams
        )
    }
}

public extension TestResults {
    /// This app's results for UDP, one stream per data connection in the order they were opened. The sender reports
    /// the datagrams it sent; the receiver its ledger, as iperf3 does.
    static func measuredUDP(sent: [(bytes: Int64, packets: Int)], endTime: Double) -> TestResults {
        udp(
            zip(StreamID.ids(count: sent.count), sent).map { id, sent in
                StreamResult(
                    id: id,
                    bytes: sent.bytes,
                    retransmits: -1,
                    packets: sent.packets,
                    startTime: 0,
                    endTime: endTime
                )
            },
            isSender: true
        )
    }

    static func measuredUDP(received ledgers: [UDPReceiveLedger], endTime: Double) -> TestResults {
        udp(
            zip(StreamID.ids(count: ledgers.count), ledgers).map { id, ledger in
                StreamResult(
                    id: id,
                    bytes: ledger.bytes,
                    retransmits: -1,
                    jitter: ledger.jitter,
                    errors: ledger.lost,
                    packets: ledger.packets,
                    startTime: 0,
                    endTime: endTime
                )
            },
            isSender: false
        )
    }

    static func measuredUDP(sent: (bytes: Int64, packets: Int), endTime: Double) -> TestResults {
        measuredUDP(sent: [sent], endTime: endTime)
    }

    static func measuredUDP(received ledger: UDPReceiveLedger, endTime: Double) -> TestResults {
        measuredUDP(received: [ledger], endTime: endTime)
    }

    private static func udp(_ streams: [StreamResult], isSender: Bool) -> TestResults {
        TestResults(
            cpuUtilTotal: 0,
            cpuUtilUser: 0,
            cpuUtilSystem: 0,
            senderHasRetransmits: isSender ? 0 : -1,
            streams: streams
        )
    }

    /// A UDP receiver's streams together, as iperf3 sums them: the lost and the packets added up, the jitter
    /// averaged. `nil` without a stream.
    var udpTotals: UDPTotals? {
        guard !streams.isEmpty else {
            return nil
        }

        return UDPTotals(
            jitter: streams.map(\.jitter).reduce(0, +) / Double(streams.count),
            lost: streams.map(\.errors).reduce(0, +),
            packets: streams.map(\.packets).reduce(0, +)
        )
    }
}

/// What a UDP test's receiver counted, all streams together.
public struct UDPTotals: Sendable, Equatable {
    /// In seconds.
    public var jitter: Double
    public var lost: Int
    public var packets: Int

    public init(jitter: Double, lost: Int, packets: Int) {
        self.jitter = jitter
        self.lost = lost
        self.packets = packets
    }
}

/// One data connection's results. TCP tests leave the UDP fields (jitter, errors, packets) at zero.
public struct StreamResult: Sendable, Equatable {
    public var id: Int
    public var bytes: Int64
    /// -1 when unknown.
    public var retransmits: Int
    public var jitter: Double
    public var errors: Int
    public var omittedErrors: Int
    public var packets: Int
    public var omittedPackets: Int
    /// Seconds from the start of the test.
    public var startTime: Double
    public var endTime: Double

    public init(
        id: Int,
        bytes: Int64,
        retransmits: Int,
        jitter: Double = 0,
        errors: Int = 0,
        omittedErrors: Int = 0,
        packets: Int = 0,
        omittedPackets: Int = 0,
        startTime: Double,
        endTime: Double
    ) {
        self.id = id
        self.bytes = bytes
        self.retransmits = retransmits
        self.jitter = jitter
        self.errors = errors
        self.omittedErrors = omittedErrors
        self.packets = packets
        self.omittedPackets = omittedPackets
        self.startTime = startTime
        self.endTime = endTime
    }
}

/// The ids iperf3 gives a test's data connections, in the order they're opened.
public enum StreamID {
    /// 1, 3, 4, 5, …: iperf3's `iperf_add_stream` numbers the first stream 1 and every later one by its position
    /// plus one, so 2 is never used. Client and server number the same way, and the server matches the client's
    /// results to its streams by these ids.
    public static func ids(count: Int) -> [Int] {
        (0 ..< count).map { $0 == 0 ? 1 : $0 + 2 }
    }
}

extension TestResults: Codable {
    private enum CodingKeys: String, CodingKey {
        case cpuUtilTotal = "cpu_util_total"
        case cpuUtilUser = "cpu_util_user"
        case cpuUtilSystem = "cpu_util_system"
        case senderHasRetransmits = "sender_has_retransmits"
        case streams
        case serverOutputText = "server_output_text"
    }
}

extension StreamResult: Codable {
    private enum CodingKeys: String, CodingKey {
        case id
        case bytes
        case retransmits
        case jitter
        case errors
        case omittedErrors = "omitted_errors"
        case packets
        case omittedPackets = "omitted_packets"
        case startTime = "start_time"
        case endTime = "end_time"
    }

    /// The omitted counts and the start and end times are newer than iperf 3.0; an older server leaves them out,
    /// so they read as zero.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        bytes = try container.decode(Int64.self, forKey: .bytes)
        retransmits = try container.decode(Int.self, forKey: .retransmits)
        jitter = try container.decode(Double.self, forKey: .jitter)
        errors = try container.decode(Int.self, forKey: .errors)
        omittedErrors = try container.decodeIfPresent(Int.self, forKey: .omittedErrors) ?? 0
        packets = try container.decode(Int.self, forKey: .packets)
        omittedPackets = try container.decodeIfPresent(Int.self, forKey: .omittedPackets) ?? 0
        startTime = try container.decodeIfPresent(Double.self, forKey: .startTime) ?? 0
        endTime = try container.decodeIfPresent(Double.self, forKey: .endTime) ?? 0
    }
}
