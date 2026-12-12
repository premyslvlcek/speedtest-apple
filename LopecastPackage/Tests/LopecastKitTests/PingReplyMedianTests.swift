//
//  PingReplyMedianTests.swift
//  LopecastKitTests
//
//  Created by Premysl Vlcek on 12.12.2026.
//

import ICMP
import LopecastKit
import Testing

@Suite struct PingReplyMedianTests {
    /// Lost pings don't count as replies, and don't pull the median down.
    @Test func theMedianIgnoresLostPings() {
        let samples = [
            PingReply(sentAt: .zero, rtt: .milliseconds(40)),
            PingReply(sentAt: .milliseconds(250), rtt: nil),
            PingReply(sentAt: .milliseconds(500), rtt: .milliseconds(60)),
            PingReply(sentAt: .milliseconds(750), rtt: .milliseconds(90))
        ]

        #expect(samples.medianRTT == .milliseconds(60))
    }

    @Test func everyPingLostHasNoMedian() {
        let samples = [PingReply(sentAt: .zero, rtt: nil)]

        #expect(samples.medianRTT == nil)
    }
}
