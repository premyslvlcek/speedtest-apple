//
//  ServerSelectorTests.swift
//  SpeedTestKitTests
//
//  Created by Premysl Vlcek on 01.10.2026.
//

import ICMP
import Testing

@testable import SpeedTestKit

@Suite struct ServerSelectorTests {
    // MARK: Candidates

    @Test func takesTheFirstServersInTheCatalogsOrder() {
        let servers = (1 ... 12).map { Server.fixture("s\($0)") }

        let candidates = ServerSelector.candidates(from: servers, maximum: 10)

        #expect(candidates.map(\.server.name) == (1 ... 10).map { "s\($0)" })
    }

    // MARK: Order

    @Test func threeRepliesBeatALowerMedianWithFewerReplies() {
        let steady = Candidate(server: .fixture("steady"), ping: replies([10, 11, 10, 12, 10]))
        let lossy = Candidate(server: .fixture("lossy"), ping: replies([4, 5]))

        #expect(ServerSelector.order([lossy, steady], minimumReplies: 3).map(\.server.name) == ["steady", "lossy"])
    }

    @Test func withinATierTheLowestMedianWins() {
        let slow = Candidate(server: .fixture("slow"), ping: replies([8, 8, 8, 8, 8]))
        let fast = Candidate(server: .fixture("fast"), ping: replies([5, 6, 5, 7, 5]))
        let justEnough = Candidate(server: .fixture("justEnough"), ping: replies([9, 9, 9]))

        let order = ServerSelector.order([slow, justEnough, fast], minimumReplies: 3)

        #expect(order.map(\.server.name) == ["fast", "slow", "justEnough"])
    }

    @Test func withoutThreeRepliesAnywhereOneOrTwoRepliesStillRank() {
        let two = Candidate(server: .fixture("two"), ping: replies([8, 9]))
        let one = Candidate(server: .fixture("one"), ping: replies([5]))
        let silent = Candidate(server: .fixture("silent"), ping: noReply)

        let order = ServerSelector.order([silent, two, one], minimumReplies: 3)

        #expect(order.map(\.server.name) == ["one", "two", "silent"])
    }

    /// The ICMP-blocked fallback (the reducer reports it as `.icmpBlocked`), and the tie-break for equal medians.
    @Test(arguments: [noReply, replies([6, 6, 6, 6, 6])])
    func equalRanksKeepTheCatalogsOrder(ping: PingState) {
        let first = Candidate(server: .fixture("first"), ping: ping)
        let second = Candidate(server: .fixture("second"), ping: ping)
        let third = Candidate(server: .fixture("third"), ping: ping)

        #expect(ServerSelector.order([first, second, third], minimumReplies: 3).map(\.server.name) == [
            "first",
            "second",
            "third"
        ])
    }

    @Test func aPendingPingCountsAsNoReply() {
        let pending = Candidate(server: .fixture("pending"))
        let replied = Candidate(server: .fixture("replied"), ping: replies([9, 9, 9, 9, 9]))

        #expect(ServerSelector.order([pending, replied], minimumReplies: 3).map(\.server.name) == [
            "replied",
            "pending"
        ])
    }

    @Test func theReplyThresholdIsConfigurable() {
        let two = Candidate(server: .fixture("two"), ping: replies([8, 8]))
        let five = Candidate(server: .fixture("five"), ping: replies([9, 9, 9, 9, 9]))

        #expect(ServerSelector.order([five, two], minimumReplies: 2).map(\.server.name) == ["two", "five"])
    }
}

@Suite struct FailoverTests {
    let first = Candidate(server: .fixture("prague", ports: 5201 ... 5205))
    let sameHost = Candidate(server: .fixture("prague 2", host: "prague", ports: 5206 ... 5210))
    let otherHost = Candidate(server: .fixture("vienna"))

    var order: [Candidate] {
        [first, sameHost, otherHost]
    }

    /// iperf3 runs one test per port: a busy port says nothing about the next one. Moving on doesn't use up the
    /// run's one change of host, even after it.
    @Test func aBusyPortMovesToTheNextPortOfTheSameServer() {
        let target = ServerSelector.failover(after: first, port: 5203, wasBusy: true, in: order, hasChangedHost: true)

        #expect(target == FailoverTarget(candidate: first, port: 5204, changesHost: false))
    }

    /// Another range of the same host would most likely fail the same way.
    @Test(arguments: [(UInt16(5205), true), (5201, false)])
    func aBusyLastPortOrAnyOtherFailureMovesToTheNextHost(port: UInt16, wasBusy: Bool) {
        let target = ServerSelector.failover(
            after: first,
            port: port,
            wasBusy: wasBusy,
            in: order,
            hasChangedHost: false
        )

        #expect(target == FailoverTarget(candidate: otherHost, port: 5201, changesHost: true))
    }

    @Test func theHostChangesOnlyOncePerRun() {
        let target = ServerSelector.failover(after: first, port: 5201, wasBusy: false, in: order, hasChangedHost: true)

        #expect(target == nil)
    }

    @Test func onlyAnotherHostLaterInTheOrderCounts() {
        // The order is best first: what comes before the failed server was already passed over.
        #expect(ServerSelector.failover(after: first, port: 5201, wasBusy: false, in: [otherHost, first, sameHost],
                                        hasChangedHost: false) == nil)
    }
}

/// A finished ping with these round-trip times, out of `sent` requests.
private func replies(_ milliseconds: [Int], sent: Int = 5) -> PingState {
    .finished(PingResult(rtts: milliseconds.map { .milliseconds($0) }, sent: sent))
}

private let noReply = PingState.finished(.noReply(sent: 5))
