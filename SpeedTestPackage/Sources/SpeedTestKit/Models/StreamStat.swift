//
//  StreamStat.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 07.12.2026.
//

import IPerf3

/// One data connection of a finished transfer, as the server measured it.
public struct StreamStat: Codable, Hashable, Sendable {
    /// The connection's average over the server's whole test, from its own start to its end.
    public var mbps: Double
    /// TCP retransmits the sender counted. `nil` when unknown: always for upload (the app sends, and it can't read its
    /// own TCP counters), and for a server that doesn't count them.
    public var retransmits: Int?

    public init(mbps: Double, retransmits: Int?) {
        self.mbps = mbps
        self.retransmits = retransmits
    }
}

public extension StreamStat {
    /// The server's results, one stat per stream in the order the connections were opened. A stream with no time
    /// (a server that ended at once) counts as 0 Mbps rather than dividing by zero.
    static func stats(from results: TestResults) -> [StreamStat] {
        let countsRetransmits = results.senderHasRetransmits == 1
        return results.streams.map { stream in
            let seconds = stream.endTime - stream.startTime
            return StreamStat(
                mbps: seconds > 0 ? Double(stream.bytes) * 8 / seconds / 1_000_000 : 0,
                retransmits: countsRetransmits && stream.retransmits >= 0 ? stream.retransmits : nil
            )
        }
    }
}
