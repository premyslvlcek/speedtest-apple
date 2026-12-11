//
//  ServeTests.swift
//  ServeFeatureTests
//
//  Created by Premysl Vlcek on 11.12.2026.
//

import ComposableArchitecture
import ConcurrencyExtras
import DependenciesTestSupport
import Foundation
import HistoryFeature
import Persistence
import ProFeature
import SpeedTestKit
import Testing
import TestSupport

@testable import ServeFeature

/// The Serve screen's reducer against a serving stream the test drives. The serving itself is `ServeService`'s
/// (SpeedTestKitTests, IPerf3Tests); these check when the screen serves and what it shows.
@MainActor
@Suite(.mainSerialExecutor) struct ServeTests {
    let info = ServedTestInfo(peer: "192.0.2.30", directions: [.received], streams: 2, duration: .seconds(10))

    /// A test that ran to its end goes into History; one the client gave up on doesn't.
    @Test func withProTheScreenServesAndFollowsEachTest() async {
        @Shared(.isPro) var isPro
        $isPro.withLock { $0 = true }
        let serving = FakeServing()
        let saved = LockIsolated<[HistoryEntry]>([])
        let finishedAt = Date(timeIntervalSince1970: 1_796_684_400)
        let store = TestStore(initialState: Serve.State()) {
            Serve()
        } withDependencies: {
            $0.serveService = serving.client
            $0.historyClient.save = { entry in saved.withValue { $0.append(entry) } }
            $0.uuid = .incrementing
            $0.date.now = finishedAt
        }

        await store.send(\.view.task) {
            $0.isVisible = true
            $0.portText = "5201"
        }
        await store.receive(\.proChanged) {
            $0.status = .starting
            $0.addresses = ["192.0.2.20"]
        }
        serving.yield(.listening(port: 5201))
        await store.receive(\.event) {
            $0.status = .listening(port: 5201)
        }
        let sample = ThroughputSample(
            elapsed: .milliseconds(250),
            totalBytes: 1_250_000,
            currentMbps: 40,
            averageMbps: 40
        )
        let result = ServedTestResult(info: info, receivedMbps: 40, sentMbps: nil, duration: .seconds(10))
        serving.yield(.testStarted(info))
        await store.receive(\.event) {
            $0.test = Serve.RunningTest(info: self.info)
        }
        serving.yield(.sample(.received, sample))
        await store.receive(\.event) {
            $0.test?.received = [sample]
        }
        serving.yield(.testFinished(result))
        await store.receive(\.event) {
            $0.test = nil
            $0.lastTest = .finished(result)
        }
        serving.yield(.testStarted(info))
        await store.receive(\.event) {
            $0.test = Serve.RunningTest(info: self.info)
        }
        serving.yield(.testEnded(peer: info.peer, .clientGaveUp))
        await store.receive(\.event) {
            $0.test = nil
            $0.lastTest = .ended(peer: self.info.peer, .clientGaveUp)
        }
        await store.send(\.view.disappeared) {
            $0.isVisible = false
            $0.status = .idle
        }

        #expect(serving.ports.value == [5201])
        #expect(saved.value == [HistoryEntry(id: UUID(0), recordedAt: finishedAt, served: result)])
    }

    @Test func withoutProNothingIsServedUntilProIsBought() async {
        @Shared(.isPro) var isPro
        let serving = FakeServing()
        let store = TestStore(initialState: Serve.State()) {
            Serve()
        } withDependencies: {
            $0.serveService = serving.client
        }

        await store.send(\.view.task) {
            $0.isVisible = true
            $0.portText = "5201"
        }
        await store.receive(\.proChanged)
        #expect(serving.ports.value.isEmpty)
        $isPro.withLock { $0 = true }
        await store.receive(\.proChanged) {
            $0.status = .starting
            $0.addresses = ["192.0.2.20"]
        }
        await store.send(\.view.disappeared) {
            $0.isVisible = false
            $0.status = .idle
        }

        #expect(serving.ports.value == [5201])
    }

    /// iOS stops a backgrounded app's listener anyway; the client is told at once instead.
    @Test func theBackgroundStopsServingAndTheForegroundStartsItAgain() async {
        @Shared(.isPro) var isPro
        $isPro.withLock { $0 = true }
        let serving = FakeServing()
        let store = TestStore(initialState: Serve.State()) {
            Serve()
        } withDependencies: {
            $0.serveService = serving.client
        }

        await store.send(\.view.task) {
            $0.isVisible = true
            $0.portText = "5201"
        }
        await store.receive(\.proChanged) {
            $0.status = .starting
            $0.addresses = ["192.0.2.20"]
        }
        serving.yield(.testStarted(info))
        await store.receive(\.event) {
            $0.test = Serve.RunningTest(info: self.info)
        }
        await store.send(\.view.scenePhaseChanged, .background) {
            $0.isInForeground = false
            $0.status = .idle
            $0.test = nil
        }
        await store.send(\.view.scenePhaseChanged, .active) {
            $0.isInForeground = true
            $0.status = .starting
        }
        await store.send(\.view.disappeared) {
            $0.isVisible = false
            $0.status = .idle
        }

        #expect(serving.ports.value == [5201, 5201])
        #expect(serving.terminations.value == 2)
    }

    @Test func aTakenPortFailsAndAnotherOneServes() async {
        @Shared(.isPro) var isPro
        $isPro.withLock { $0 = true }
        let serving = FakeServing()
        let store = TestStore(initialState: Serve.State()) {
            Serve()
        } withDependencies: {
            $0.serveService = serving.client
        }

        await store.send(\.view.task) {
            $0.isVisible = true
            $0.portText = "5201"
        }
        await store.receive(\.proChanged) {
            $0.status = .starting
            $0.addresses = ["192.0.2.20"]
        }
        serving.fail(ServeError.portInUse(5201))
        await store.receive(\.serveResponse) {
            $0.status = .failed(.portInUse(5201))
        }
        await store.send(\.view.portChanged, "5202") {
            $0.portText = "5202"
        }
        await store.send(\.view.portSubmitted) {
            $0.$port.withLock { $0 = 5202 }
            $0.status = .starting
        }
        await store.send(\.view.disappeared) {
            $0.isVisible = false
            $0.status = .idle
        }

        #expect(serving.ports.value == [5201, 5202])
    }

    @Test func aPortThatIsNoPortIsUndone() async {
        let store = TestStore(initialState: Serve.State()) {
            Serve()
        }

        await store.send(\.view.portChanged, "70000") {
            $0.portText = "70000"
        }
        await store.send(\.view.portSubmitted) {
            $0.portText = "5201"
        }
    }

    @Test(arguments: [
        ("5202", 5202),
        (" 80 ", 80),
        ("0", nil),
        ("65536", nil),
        ("52a1", nil),
        ("", nil),
        ("٥٢٠١", nil)
    ] as [(String, Int?)])
    func whatCountsAsAPort(text: String, port: Int?) {
        #expect(Serve.port(from: text) == port)
    }
}

/// `ServeService` with a stream per `serve` call that the test drives: it yields events, fails it, and counts the
/// streams whose iteration ended (Stop).
final class FakeServing: Sendable {
    let ports = LockIsolated<[UInt16]>([])
    let terminations = LockIsolated(0)
    private let continuations = LockIsolated<[AsyncThrowingStream<ServeEvent, any Error>.Continuation]>([])

    var client: ServeService {
        ServeService(
            serve: { port in
                self.ports.withValue { $0.append(port) }
                let (stream, continuation) = AsyncThrowingStream.makeStream(
                    of: ServeEvent.self,
                    throwing: (any Error).self
                )
                continuation.onTermination = { termination in
                    if case .cancelled = termination {
                        self.terminations.withValue { $0 += 1 }
                    }
                }
                self.continuations.withValue { $0.append(continuation) }
                return stream
            },
            localAddresses: { ["192.0.2.20"] }
        )
    }

    func yield(_ event: ServeEvent) {
        continuations.value.last?.yield(event)
    }

    func fail(_ error: any Error) {
        continuations.value.last?.finish(throwing: error)
    }
}
