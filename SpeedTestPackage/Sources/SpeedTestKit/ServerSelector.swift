//
//  ServerSelector.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 01.10.2026.
//

import ICMP

/// Which servers to ping, in what order to try them, and where to go when one can't start.
public enum ServerSelector {
    /// The first `maximum` servers, in the catalog's order. Latency decides between them.
    public static func candidates(from servers: [Server], maximum: Int) -> [Candidate] {
        servers.prefix(maximum).map { Candidate(server: $0) }
    }

    /// The full fallback order:
    /// 1. servers with at least `minimumReplies` replies, by lowest median
    /// 2. servers with fewer, but at least one, by lowest median
    /// 3. servers with no reply (or still pending), in the catalog's order
    ///
    /// Ties go to the earlier one in the input. The first entry is the server to measure.
    public static func order(_ candidates: [Candidate], minimumReplies: Int) -> [Candidate] {
        candidates.enumerated()
            .sorted { lhs, rhs in
                rankKey(lhs.element, offset: lhs.offset, minimumReplies: minimumReplies)
                    < rankKey(rhs.element, offset: rhs.offset, minimumReplies: minimumReplies)
            }
            .map(\.element)
    }

    /// Where a download that never started goes next, or `nil` when the run should end:
    /// - a busy port moves on to the next port of the same server, without using up the run's one change of host;
    /// - anything else, or a busy last port, moves to the next server in `order` on another host, once per run.
    ///   A second range of a host that just failed would most likely fail the same way.
    public static func failover(
        after failed: Candidate,
        port: UInt16,
        wasBusy: Bool,
        in order: [Candidate],
        hasChangedHost: Bool
    ) -> FailoverTarget? {
        if wasBusy, port < failed.server.ports.upperBound {
            return FailoverTarget(candidate: failed, port: port + 1, changesHost: false)
        }
        guard !hasChangedHost, let index = order.firstIndex(of: failed) else {
            return nil
        }

        return order[(index + 1)...]
            .first { $0.server.host != failed.server.host }
            .map { FailoverTarget(candidate: $0, port: $0.server.ports.lowerBound, changesHost: true) }
    }

    /// How much a candidate's ping can be trusted, best first. Cases compare in declaration order.
    private enum Tier: Comparable {
        case enoughReplies
        case someReplies
        case noReply

        init(received: Int, minimumReplies: Int) {
            if received >= minimumReplies {
                self = .enoughReplies
            } else if received > 0 {
                self = .someReplies
            } else {
                self = .noReply
            }
        }
    }

    /// Tier, median, input position. A missing median counts as zero, so the position decides.
    private static func rankKey(
        _ candidate: Candidate,
        offset: Int,
        minimumReplies: Int
    ) -> (Tier, Duration, Int) {
        let result = candidate.pingResult
        let tier = Tier(received: result?.received ?? 0, minimumReplies: minimumReplies)
        return (tier, result?.median ?? .zero, offset)
    }
}

/// The server and port a failover tries next.
public struct FailoverTarget: Sendable, Equatable {
    public let candidate: Candidate
    public let port: UInt16
    /// True when it moves to another host, which a run does only once.
    public let changesHost: Bool
}
