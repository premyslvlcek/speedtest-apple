//
//  PingResultTests.swift
//  ICMPTests
//
//  Created by Premysl Vlcek on 01.10.2026.
//

import ICMP
import Testing

@Suite struct PingResultTests {
    @Test func medianOfAnOddCountIsTheMiddleValue() {
        let result = PingResult(rtts: [.milliseconds(9), .milliseconds(5), .milliseconds(7)], sent: 5)

        #expect(result.median == .milliseconds(7))
    }

    @Test func medianOfAnEvenCountIsTheMeanOfTheMiddleTwo() {
        let result = PingResult(
            rtts: [.milliseconds(8), .milliseconds(4), .milliseconds(6), .milliseconds(10)],
            sent: 5
        )

        #expect(result.median == .milliseconds(7))
    }

    /// In arrival order, not sorted: 5 → 9 → 7 differ by 4 and 2.
    @Test func jitterIsTheMeanDifferenceBetweenConsecutiveReplies() {
        let result = PingResult(rtts: [.milliseconds(5), .milliseconds(9), .milliseconds(7)], sent: 5)

        #expect(result.jitter == .milliseconds(3))
    }

    @Test func oneReplyHasNoJitter() {
        let result = PingResult(rtts: [.milliseconds(5)], sent: 5)

        #expect(result.jitter == nil)
    }

    @Test func noReplyHasNoMedian() {
        let result = PingResult.noReply(sent: 5)

        #expect(result.median == nil)
    }
}
