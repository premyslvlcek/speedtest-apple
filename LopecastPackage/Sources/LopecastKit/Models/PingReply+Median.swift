//
//  PingReply+Median.swift
//  LopecastKit
//
//  Created by Premysl Vlcek on 12.12.2026.
//

import ICMP

public extension [PingReply] {
    /// The median of the replies; `nil` without one. Lost pings don't count.
    var medianRTT: Duration? {
        PingResult(rtts: compactMap(\.rtt), sent: count).median
    }
}
