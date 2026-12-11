//
//  SpeedTestModeTests.swift
//  SpeedTestFeatureTests
//
//  Created by Premysl Vlcek on 11.12.2026.
//

import ComposableArchitecture
import HistoryFeature
import Persistence
import ProFeature
import ServeFeature
import SpeedTestKit
import SQLiteData
import Testing
import TestSupport

@testable import SpeedTestFeature

/// The Test / Serve switch: when it moves, and what Serve asks of the screen around it.
@MainActor
@Suite(.mainSerialExecutor, .dependency(\.defaultDatabase, AppDatabase.inMemory())) struct SpeedTestModeTests {
    @Test func theSwitchMovesWhenNothingRuns() async {
        let store = TestStore(initialState: SpeedTest.State()) {
            SpeedTest()
        }

        await store.send(\.view.modeChanged, .serve) {
            $0.mode = .serve
        }
    }

    @Test func theSwitchWaitsWhileARunGoesOn() async {
        var state = SpeedTest.State()
        state.phase = .downloading
        let store = TestStore(initialState: state) {
            SpeedTest()
        }

        await store.send(\.view.modeChanged, .serve)
    }

    @Test func theSwitchWaitsWhileAClientTests() async {
        var state = SpeedTest.State()
        state.mode = .serve
        state.serve.test = Serve.RunningTest(info: ServedTestInfo(
            peer: "192.0.2.30",
            directions: [.received],
            streams: 1,
            duration: .seconds(10)
        ))
        let store = TestStore(initialState: state) {
            SpeedTest()
        }

        await store.send(\.view.modeChanged, .test)
    }

    @Test func unlockingServingOpensTheProSheet() async {
        let store = TestStore(initialState: SpeedTest.State()) {
            SpeedTest()
        }

        await store.send(\.serve.view.unlockTapped) {
            $0.paywall = Paywall.State(reason: .serving)
        }
    }

    /// History opens on the results of the screen it's opened from.
    @Test(arguments: [(SpeedTest.Mode.test, History.Kind.tests), (.serve, .served)])
    func historyOpensOnTheMode(mode: SpeedTest.Mode, kind: History.Kind) async {
        var state = SpeedTest.State()
        state.mode = mode
        let store = TestStore(initialState: state) {
            SpeedTest()
        }

        await store.send(\.view.historyTapped) {
            $0.history = History.State(kind: kind)
        }
    }

    /// A new run starts from a clean screen, but Serve's listener keeps running, so its state stays.
    @Test func aNewRunKeepsServe() {
        var state = SpeedTest.State()
        state.mode = .serve
        state.serve.status = .listening(port: 5201)
        state.phase = .finished

        state.reset()

        #expect(state.mode == .serve)
        #expect(state.serve.status == .listening(port: 5201))
        #expect(state.phase == .idle)
    }
}
