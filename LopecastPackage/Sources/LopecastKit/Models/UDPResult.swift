//
//  UDPResult.swift
//  LopecastKit
//
//  Created by Premysl Vlcek on 12.12.2026.
//

/// What one UDP direction measured, from its receiver: the phone for a download, the server for an upload.
public struct UDPResult: Codable, Equatable, Sendable {
    public var jitterMilliseconds: Double
    /// The datagrams that never came, of `packets` sent.
    public var lost: Int
    public var packets: Int

    public init(jitterMilliseconds: Double, lost: Int, packets: Int) {
        self.jitterMilliseconds = jitterMilliseconds
        self.lost = lost
        self.packets = packets
    }

    /// `nil` without a datagram.
    public var lossPercent: Double? {
        packets > 0 ? Double(lost) / Double(packets) * 100 : nil
    }
}

/// The loss over one stretch of a UDP direction, for the graph: every 0.5 s of a download, every second of an
/// upload as the server reported it.
public struct UDPLossInterval: Codable, Equatable, Sendable {
    /// Seconds from the direction's first datagram.
    public var start: Double
    public var end: Double
    public var lost: Int
    public var packets: Int

    public init(start: Double, end: Double, lost: Int, packets: Int) {
        self.start = start
        self.end = end
        self.lost = lost
        self.packets = packets
    }

    public var lossPercent: Double {
        packets > 0 ? Double(lost) / Double(packets) * 100 : 0
    }
}

public enum UDPMeterEvent: Equatable, Sendable {
    /// A download's loss so far, every 0.5 s.
    case interval(UDPLossInterval)
    /// The end: the receiver's totals, and an upload's intervals from the server's report (a download's came one by
    /// one).
    case result(UDPResult, intervals: [UDPLossInterval])
}

/// Why a UDP direction measured nothing. It never fails the run: the TCP results stand.
public enum UDPFailure: Error, Equatable, Sendable {
    /// The server never answered the UDP handshake: UDP to it is most likely blocked.
    case blocked
    /// Anything else: refused, stalled, lost.
    case failed
}
