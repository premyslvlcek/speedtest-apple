//
//  SpeedTestModeTests.swift
//  LopecastFeatureTests
//
//  Created by Premysl Vlcek on 11.12.2026.
//

import ComposableArchitecture
import HistoryFeature
import LopecastKit
import Persistence
import ProFeature
import ServeFeature
import SQLiteData
import Testing
import TestSupport

@testable import LopecastFeature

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

    /// Shortcuts' Run Speed Test starts a run as Start does, from the Test screen.
    @Test func aShortcutStartsARunOnTheTestScreen() async {
        var state = SpeedTest.State()
        state.mode = .serve
        let store = TestStore(initialState: state) {
            SpeedTest()
        } withDependencies: {
            $0.serverCatalog = RunFakes.Catalog([]).client
            $0.clientIPLookup = RunFakes.clientIPLookup()
        }
        store.exhaustivity = .off

        await store.send(\.runRequested) {
            $0.mode = .test
            $0.phase = .fetchingServers
        }
        await store.receive(\.serversLoaded)
    }

    /// Nor does it cut off a run or a client's test.
    @Test func aShortcutLeavesARunGoingOn() async {
        var state = SpeedTest.State()
        state.phase = .downloading
        let store = TestStore(initialState: state) {
            SpeedTest()
        }

        await store.send(\.runRequested)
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
