//
//  HistoryTests.swift
//  HistoryFeatureTests
//
//  Created by Premysl Vlcek on 02.10.2026.
//

import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Persistence
import ProFeature
import SpeedTestKit
import SQLiteData
import Testing
import TestSupport

@testable import HistoryFeature

/// Each test has its own history, in an in-memory database.
@MainActor
@Suite(.mainSerialExecutor, .dependency(\.defaultDatabase, AppDatabase.inMemory()))
struct HistoryTests {
    @Dependency(\.defaultDatabase) var database

    @Test func theLiveClientSavesARunThatTheListShowsFirst() async throws {
        try await insert([Self.monday])

        HistoryClient.live.save(Self.entry(Self.tuesday))

        let state = History.State()
        #expect(state.entries.map(\.date) == [Self.tuesday, Self.monday])
    }

    @Test func deletingARowRemovesThatEntry() async throws {
        try await insert([Self.wednesday, Self.tuesday, Self.monday])
        let store = TestStore(initialState: History.State()) {
            History()
        }

        await store.send(\.view.deleteTapped, IndexSet(integer: 1))
        await store.finish()

        #expect(try await dates() == [Self.wednesday, Self.monday])
    }

    @Test func clearAsksFirstThenDeletesEverything() async throws {
        try await insert([Self.tuesday, Self.monday])
        let store = TestStore(initialState: History.State()) {
            History()
        }

        await store.send(\.view.clearTapped) {
            $0.alert = .clearAll
        }
        await store.send(\.alert.presented.clearAll) {
            $0.alert = nil
        }
        await store.finish()

        #expect(try await dates().isEmpty)
    }

    @Test func doneDismissesTheSheet() async {
        let dismissed = LockIsolated(false)
        let store = TestStore(initialState: History.State()) {
            History()
        } withDependencies: {
            $0.dismiss = DismissEffect { dismissed.setValue(true) }
        }

        await store.send(\.view.doneTapped)

        #expect(dismissed.value)
    }

    // MARK: - Support

    /// One run past the free limit: the oldest is hidden, still stored, and back with Pro.
    @Test func theFreeVersionShowsTheNewestRunsAndCountsTheRest() async throws {
        let days = (0 ... ProLimits.freeHistoryRuns).map { Self.monday.addingTimeInterval(Double($0) * 86400) }
        try await insert(days)

        let state = History.State()
        #expect(state.visibleEntries.map(\.date) == Array(days.reversed().prefix(ProLimits.freeHistoryRuns)))
        #expect(state.hiddenCount == 1)

        @Shared(.isPro) var isPro
        $isPro.withLock { $0 = true }
        #expect(state.visibleEntries.count == days.count)
        #expect(state.hiddenCount == 0)
    }

    /// A row with stream details opens them with Pro, the paywall without; a run from before they were recorded
    /// doesn't react.
    @Test func aRowOpensItsStreamDetailsWithPro() async {
        var entry = Self.entry(Self.monday)
        entry.downloadStreams = [StreamStat(mbps: 240, retransmits: 2)]
        @Shared(.isPro) var isPro
        let store = TestStore(initialState: History.State()) {
            History()
        }

        await store.send(\.view.rowTapped, Self.entry(Self.tuesday))
        await store.send(\.view.rowTapped, entry) {
            $0.paywall = Paywall.State(reason: .streamDetails)
        }
        await store.send(\.paywall.dismiss) {
            $0.paywall = nil
        }
        $isPro.withLock { $0 = true }
        await store.send(\.view.rowTapped, entry) {
            $0.details = StreamDetails.State(entry: entry)
        }
    }

    /// The streams are stored as JSON beside the rest of the run, and come back as they went in.
    @Test func streamDetailsAreSavedWithTheRun() {
        var entry = Self.entry(Self.monday)
        entry.downloadStreams = [StreamStat(mbps: 240, retransmits: 2), StreamStat(mbps: 220, retransmits: 0)]
        entry.uploadStreams = [StreamStat(mbps: 50, retransmits: nil)]

        HistoryClient.live.save(entry)

        #expect(History.State().entries == [entry])
    }

    @Test func unlockOpensThePaywallForTheHistoryLimit() async {
        let store = TestStore(initialState: History.State()) {
            History()
        }

        await store.send(\.view.unlockTapped) {
            $0.paywall = Paywall.State(reason: .history)
        }
    }

    static let monday = Date(timeIntervalSince1970: 1_790_640_000)
    static let tuesday = monday.addingTimeInterval(86400)
    static let wednesday = tuesday.addingTimeInterval(86400)

    /// One entry per date, its id derived from the date so each is distinct.
    private func insert(_ dates: [Date]) async throws {
        try await database.write { db in
            for date in dates {
                try HistoryEntry.insert { Self.entry(date) }.execute(db)
            }
        }
    }

    /// The saved runs' dates, newest first, as the list orders them.
    private func dates() async throws -> [Date] {
        try await database.read { db in
            try HistoryEntry.order { $0.date.desc() }.fetchAll(db).map(\.date)
        }
    }

    nonisolated static func entry(_ date: Date) -> HistoryEntry {
        HistoryEntry(
            id: UUID(Int(date.timeIntervalSince1970)),
            recordedAt: date,
            serverName: "Homelab",
            serverHost: "homelab.example.invalid",
            pingMilliseconds: 6,
            downloadMbps: 248,
            uploadMbps: nil,
            ipAddress: nil,
            ipProvider: nil
        )
    }
}
