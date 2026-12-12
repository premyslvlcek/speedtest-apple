//
//  ServeMeasurementTests.swift
//  LopecastKitTests
//
//  Created by Premysl Vlcek on 11.12.2026.
//

import Clocks
import ConcurrencyExtras
import IPerf3
import Testing
import TestSupport

@testable import LopecastKit

/// The served test's watch on a `TestClock`, against a fake session moving a steady 40 Mbps each way.
@Suite(.mainSerialExecutor, .timeLimit(.minutes(1))) struct ServeMeasurementTests {
    let interval = SpeedTestConfiguration.standard.sampleInterval

    @Test func whatTheClientSendsIsSampledFromTheFirstByteAndAveragedAtTheEnd() async {
        let clock = TestClock()
        let fake = FakeServedSession(clock: clock, directions: [.received], run: .endsAfter(.seconds(2)))
        let events = LockIsolated<[ServeEvent]>([])

        async let served: Void = serve(fake, on: clock, into: events)
        await clock.advance(by: .seconds(3))
        await served

        let samples = events.value.compactMap(\.receivedSample)
        #expect(events.value.first == .testStarted(fake.info))
        #expect(Array(samples.map(\.elapsed).prefix(7)) == (1 ... 7).map { interval * $0 })
        #expect(samples.allSatisfy { $0.currentMbps == 40 })
        #expect(events.value.last == .testFinished(ServedTestResult(
            info: fake.info,
            receivedMbps: 40,
            sentMbps: nil,
            duration: .seconds(2)
        )))
    }

    @Test func aUDPTestEndsWithItsJitterAndLoss() async {
        let clock = TestClock()
        let udp = UDPResult(jitterMilliseconds: 0.4, lost: 3, packets: 450)
        let fake = FakeServedSession(clock: clock, directions: [.received], run: .endsAfter(.seconds(2), udp: udp))
        let events = LockIsolated<[ServeEvent]>([])

        async let served: Void = serve(fake, on: clock, into: events)
        await clock.advance(by: .seconds(3))
        await served

        guard case let .testFinished(result) = events.value.last else {
            Issue.record("The test didn't finish")
            return
        }
        #expect(result.udp == udp)
    }

    /// What this device sends counts as the network stack takes it, as an upload's bytes do: its first second is
    /// neither shown nor averaged.
    @Test func whatThisDeviceSendsLeavesOutItsFirstSecond() async {
        let clock = TestClock()
        let fake = FakeServedSession(clock: clock, directions: [.sent], run: .endsAfter(.seconds(3)))
        let events = LockIsolated<[ServeEvent]>([])

        async let served: Void = serve(fake, on: clock, into: events)
        await clock.advance(by: .seconds(4))
        await served

        let samples = events.value.compactMap(\.sentSample)
        #expect(samples.first?.elapsed == .milliseconds(1250))
        #expect(events.value.compactMap(\.receivedSample).isEmpty)
        guard case let .testFinished(result) = events.value.last else {
            Issue.record("The test didn't finish")
            return
        }
        #expect(result.sentMbps == 40)
        #expect(result.receivedMbps == nil)
    }

    @Test func bothDirectionsOfABidirectionalTestAreSampled() async {
        let clock = TestClock()
        let fake = FakeServedSession(clock: clock, directions: [.received, .sent], run: .endsAfter(.seconds(2)))
        let events = LockIsolated<[ServeEvent]>([])

        async let served: Void = serve(fake, on: clock, into: events)
        await clock.advance(by: .seconds(3))
        await served

        #expect(!events.value.compactMap(\.receivedSample).isEmpty)
        #expect(!events.value.compactMap(\.sentSample).isEmpty)
        guard case let .testFinished(result) = events.value.last else {
            Issue.record("The test didn't finish")
            return
        }
        #expect(result.receivedMbps == 40)
        #expect(result.sentMbps == 40)
    }

    @Test func noFirstByteWithinTheStallTimeoutEndsTheTest() async {
        let clock = TestClock()
        let fake = FakeServedSession(
            clock: clock,
            directions: [.received],
            run: .untilCancelled,
            firstByteArrives: false
        )
        let events = LockIsolated<[ServeEvent]>([])

        async let served: Void = serve(fake, on: clock, into: events)
        await clock.advance(by: SpeedTestConfiguration.standard.stallTimeout)
        await served

        #expect(fake.wasCancelled)
        #expect(events.value == [.testEnded(peer: fake.info.peer, .timedOut)])
    }

    @Test func aTestStillGoingAStallTimeoutAfterItsLengthIsEnded() async {
        let clock = TestClock()
        let fake = FakeServedSession(clock: clock, directions: [.received], duration: .seconds(1), run: .untilCancelled)
        let events = LockIsolated<[ServeEvent]>([])

        async let served: Void = serve(fake, on: clock, into: events)
        await clock.advance(by: .seconds(10))
        #expect(!fake.wasCancelled)
        await clock.advance(by: .seconds(2))
        await served

        #expect(fake.wasCancelled)
        #expect(events.value.last == .testEnded(peer: fake.info.peer, .timedOut))
    }

    @Test func aTestTheClientGaveUpOnIsReported() async {
        let clock = TestClock()
        let fake = FakeServedSession(
            clock: clock,
            directions: [.received],
            run: .fails(IPerf3Error.clientTerminated),
            firstByteArrives: false
        )
        let events = LockIsolated<[ServeEvent]>([])

        await serve(fake, on: clock, into: events)

        #expect(events.value == [.testEnded(peer: fake.info.peer, .clientGaveUp)])
    }

    @Test(arguments: [
        (IPerf3Error.requestRefused(code: 13), ServedTestEnd.refused(code: 13)),
        (.clientTerminated, .clientGaveUp),
        (.connectionClosed, .failed)
    ])
    func howATestEnded(error: IPerf3Error, expected: ServedTestEnd) {
        #expect(ServeMeasurement.end(after: error) == expected)
    }
}

private extension ServeMeasurementTests {
    func serve(_ fake: FakeServedSession, on clock: TestClock<Duration>, into events: LockIsolated<[ServeEvent]>) async {
        await ServeMeasurement(clock: clock, configuration: .standard).serve(fake.session) { event in
            events.withValue { $0.append(event) }
        }
    }
}

private extension ServeEvent {
    var receivedSample: ThroughputSample? {
        if case let .sample(.received, sample) = self {
            sample
        } else {
            nil
        }
    }

    var sentSample: ThroughputSample? {
        if case let .sample(.sent, sample) = self {
            sample
        } else {
            nil
        }
    }
}
