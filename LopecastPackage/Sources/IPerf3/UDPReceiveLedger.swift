//
//  UDPReceiveLedger.swift
//  IPerf3
//
//  Created by Premysl Vlcek on 12.12.2026.
//

/// What the receiving side of a UDP stream counts, by iperf3's rules (`iperf_udp_recv`), so both ends of a test
/// report the same way:
///
/// - A number past the next expected one counts the gap as lost; a number at or below the highest seen is out of
///   order and takes one loss back.
/// - Jitter is RFC 1889's: the change in transit time (arrival minus the sender's timestamp, so the two clocks
///   needn't agree) between consecutive datagrams, smoothed by 1/16.
public struct UDPReceiveLedger: Sendable, Equatable {
    public private(set) var bytes: Int64 = 0
    /// The highest datagram number seen, which iperf3 reports as the packets.
    public private(set) var packets = 0
    /// The datagrams that never came, as far as can be told yet.
    public private(set) var lost = 0
    public private(set) var outOfOrder = 0
    /// In seconds.
    public private(set) var jitter = 0.0
    private var previousTransit: Double?

    public init() {}

    /// `arrivedAt` is in seconds on this side's clock.
    public mutating func record(_ header: UDPDatagramHeader, size: Int, arrivedAt: Double) {
        bytes += Int64(size)

        let sequence = Int(header.sequence)
        if sequence > packets {
            lost += sequence - 1 - packets
            packets = sequence
        } else {
            outOfOrder += 1
            if lost > 0 {
                lost -= 1
            }
        }

        let transit = arrivedAt - header.sentAt
        let change = abs(transit - (previousTransit ?? transit))
        previousTransit = transit
        jitter += (change - jitter) / 16
    }
}
