//
//  PingResult.swift
//  ICMP
//
//  Created by Premysl Vlcek on 01.10.2026.
//

/// What came back from one `ping()` call.
public struct PingResult: Sendable, Equatable {
    /// Round-trip times of the replies, in the order they arrived.
    public var rtts: [Duration]
    public var sent: Int

    public init(rtts: [Duration], sent: Int) {
        self.rtts = rtts
        self.sent = sent
    }

    public var received: Int {
        rtts.count
    }

    /// The median round-trip time; for an even count, the mean of the middle two. `nil` with no replies.
    public var median: Duration? {
        guard !rtts.isEmpty else {
            return nil
        }

        let sorted = rtts.sorted()
        let middle = sorted.count / 2

        if sorted.count.isMultiple(of: 2) {
            return (sorted[middle - 1] + sorted[middle]) / 2
        }

        return sorted[middle]
    }

    /// How much the round trip varies: the mean difference between consecutive replies, in the order they arrived
    /// (RFC 3550's idea without its smoothing). `nil` with fewer than two replies.
    public var jitter: Duration? {
        guard rtts.count > 1 else {
            return nil
        }

        let differences = zip(rtts, rtts.dropFirst()).map { $0 < $1 ? $1 - $0 : $0 - $1 }
        return differences.reduce(.zero, +) / differences.count
    }

    public var isReachable: Bool {
        received > 0
    }

    public static func noReply(sent: Int) -> PingResult {
        PingResult(rtts: [], sent: sent)
    }
}

/// One request of `Pinger.pingContinuously`: when it went out, from the start, and its round trip, or `nil` when no
/// reply came back within the timeout.
public struct PingReply: Sendable, Equatable {
    public var sentAt: Duration
    public var rtt: Duration?

    public init(sentAt: Duration, rtt: Duration?) {
        self.sentAt = sentAt
        self.rtt = rtt
    }
}
