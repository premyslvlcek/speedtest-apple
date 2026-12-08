//
//  TestOptionsFormTests.swift
//  SpeedTestFeatureTests
//
//  Created by Premysl Vlcek on 07.12.2026.
//

import ComposableArchitecture
import DependenciesTestSupport
import Persistence
import ProFeature
import SpeedTestKit
import SQLiteData
import Testing
import TestSupport

@testable import SpeedTestFeature

/// The Options sheet: Pro changes the options and the iCloud switch, the free version can only unlock them.
@MainActor
@Suite(.mainSerialExecutor, .dependency(\.defaultDatabase, AppDatabase.inMemory())) struct TestOptionsFormTests {
    @Dependency(\.defaultDatabase) var database

    @Test func theFreeVersionCannotChangeTheOptions() async throws {
        let store = TestStore(initialState: TestOptionsForm.State()) {
            TestOptionsForm()
        }

        await store.send(\.view.streamsChanged, 8)
        await store.send(\.view.downloadSecondsChanged, 30)
        await store.send(\.view.syncToggled, false)
        await store.finish()

        #expect(try await stored() == nil)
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

    /// Each change is stored within the ranges, building on the last; Reset stores the standard options, so it syncs
    /// to the other devices too.
    @Test func proChangesWithinTheRangesAndResets() async throws {
        @Shared(.isPro) var isPro
        $isPro.withLock { $0 = true }
        let store = TestStore(initialState: TestOptionsForm.State()) {
            TestOptionsForm()
        }

        // Both before either is stored: the second builds on the first.
        await store.send(\.view.streamsChanged, 8)
        await store.send(\.view.uploadSecondsChanged, 90)
        await store.finish()
        #expect(try await stored() == TestOptions(streams: 8, downloadSeconds: 15, uploadSeconds: 60))
        await store.send(\.view.resetTapped)
        await store.finish()
        #expect(try await stored() == .standard)
        await store.send(\.view.syncToggled, false) {
            $0.$syncsWithICloud.withLock { $0 = false }
        }
    }

    /// The stored row's options, straight from the database.
    private func stored() async throws -> TestOptions? {
        try await database.read { db in
            try StoredTestOptions.row.fetchOne(db)
        }?.options
    }
}
