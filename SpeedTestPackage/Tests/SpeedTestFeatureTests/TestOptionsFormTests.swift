//
//  TestOptionsFormTests.swift
//  SpeedTestFeatureTests
//
//  Created by Premysl Vlcek on 07.12.2026.
//

import ComposableArchitecture
import ProFeature
import SpeedTestKit
import Testing
import TestSupport

@testable import SpeedTestFeature

/// The Options sheet: Pro changes the options and the iCloud switch, the free version can only unlock them.
@MainActor
@Suite(.mainSerialExecutor) struct TestOptionsFormTests {
    @Test func theFreeVersionCannotChangeTheOptions() async {
        let store = TestStore(initialState: TestOptionsForm.State()) {
            TestOptionsForm()
        }

        await store.send(\.view.streamsChanged, 8)
        await store.send(\.view.downloadSecondsChanged, 30)
        await store.send(\.view.syncToggled, false)

        #expect(store.state.options == .standard)
        #expect(store.state.syncsWithICloud)
    }

    @Test func unlockOpensThePaywallForTheOptions() async {
        let store = TestStore(initialState: TestOptionsForm.State()) {
            TestOptionsForm()
        }

        await store.send(\.view.unlockTapped) {
            $0.paywall = Paywall.State(reason: .testOptions)
        }
    }

    /// Changes are kept within the ranges, and Reset puts back the standard options.
    @Test func proChangesWithinTheRangesAndResets() async {
        @Shared(.isPro) var isPro
        $isPro.withLock { $0 = true }
        let store = TestStore(initialState: TestOptionsForm.State()) {
            TestOptionsForm()
        }

        await store.send(\.view.streamsChanged, 8) {
            $0.$options.withLock { $0.streams = 8 }
        }
        await store.send(\.view.uploadSecondsChanged, 90) {
            $0.$options.withLock { $0.uploadSeconds = 60 }
        }
        await store.send(\.view.resetTapped) {
            $0.$options.withLock { $0 = .standard }
        }
        await store.send(\.view.syncToggled, false) {
            $0.$syncsWithICloud.withLock { $0 = false }
        }
    }
}
