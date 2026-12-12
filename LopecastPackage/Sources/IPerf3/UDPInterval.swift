//
//  UDPInterval.swift
//  IPerf3
//
//  Created by Premysl Vlcek on 12.12.2026.
//

import Foundation

/// What a UDP test's receiver counted over a stretch of it.
public struct UDPInterval: Sendable, Equatable {
    /// Seconds from the start of the test.
    public var start: Double
    public var end: Double
    /// The datagrams that never came, of `packets` the sender sent in the interval.
    public var lost: Int
    public var packets: Int
    /// In milliseconds, as iperf3's report gives it.
    public var jitterMilliseconds: Double

    public init(start: Double, end: Double, lost: Int, packets: Int, jitterMilliseconds: Double) {
        self.start = start
        self.end = end
        self.lost = lost
        self.packets = packets
        self.jitterMilliseconds = jitterMilliseconds
    }
}

public extension UDPInterval {
    /// The intervals of iperf3's text report for a UDP test, as a server running without `-J` sends it with
    /// `--get-server-output`: one line per reporting interval, until the summary below the dashed line.
    ///
    ///     [  5]   0.00-1.01   sec   129 KBytes  1.05 Mbits/sec  0.018 ms  0/94 (0%)
    ///
    /// Lines that don't read that way (the headers, a TCP report, another format) are skipped, so a report this
    /// can't read gives no intervals rather than wrong ones.
    static func intervals(fromServerOutput text: String) -> [UDPInterval] {
        var intervals: [UDPInterval] = []
        for line in text.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("- - -") {
                break
            }
            if let interval = interval(fromLine: String(line)) {
                intervals.append(interval)
            }
        }
        return intervals
    }

    private static func interval(fromLine line: String) -> UDPInterval? {
        // A literal per call: a `Regex` isn't `Sendable`, so it can't be a static constant.
        let pattern = /^\[\s*\d+\]\s+(\d+\.\d+)-(\d+\.\d+)\s+sec\s.*?\s(\d+(?:\.\d+)?)\s+ms\s+(-?\d+)\/(\d+)\s/
        guard let match = (line + " ").firstMatch(of: pattern),
              let start = Double(match.1),
              let end = Double(match.2),
              let jitter = Double(match.3),
              let lost = Int(match.4),
              let packets = Int(match.5)
        else {
            return nil
        }

        return UDPInterval(start: start, end: end, lost: max(lost, 0), packets: packets, jitterMilliseconds: jitter)
    }
}
