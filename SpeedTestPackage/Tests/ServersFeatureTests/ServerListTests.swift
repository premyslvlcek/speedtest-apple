//
//  ServerListTests.swift
//  ServersFeatureTests
//
//  Created by Premysl Vlcek on 02.12.2026.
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

@testable import ServersFeature

/// Adding, editing, choosing and deleting saved servers, against an in-memory database.
@MainActor
@Suite(.mainSerialExecutor, .dependency(\.defaultDatabase, AppDatabase.inMemory()))
struct ServerListTests {
    @Dependency(\.defaultDatabase) var database

    static let homelab = SavedServer(id: UUID(1), name: "Homelab", host: "homelab.example.invalid", port: 5201)

    @Test func savingANewServerWritesItWithANewIDAndCloses() async throws {
        let dismissed = LockIsolated(false)
        let store = TestStore(initialState: ServerForm.State()) {
            ServerForm()
        } withDependencies: {
            $0.uuid = .incrementing
            $0.dismiss = DismissEffect { dismissed.setValue(true) }
        }
        let fields = ServerFields(name: "", host: "nas.local", port: "5201")

        await store.send(.binding(.set(\.fields, fields))) {
            $0.fields = fields
        }
        await store.send(\.view.saveTapped)

        #expect(try await rows() == [SavedServer(id: UUID(0), name: "nas.local", host: "nas.local", port: 5201)])
        #expect(dismissed.value)
    }

    @Test func editingKeepsTheRowAndItsID() async throws {
        try await insert(Self.homelab)
        let store = TestStore(initialState: ServerForm.State(editing: Self.homelab)) {
            ServerForm()
        } withDependencies: {
            $0.dismiss = DismissEffect {}
        }
        var fields = ServerForm.State(editing: Self.homelab).fields
        fields.port = "5202"

        await store.send(.binding(.set(\.fields, fields))) {
            $0.fields = fields
        }
        await store.send(\.view.saveTapped)

        var edited = Self.homelab
        edited.port = 5202
        #expect(try await rows() == [edited])
    }

    @Test func choosingASavedServerRemembersIt() async throws {
        try await insert(Self.homelab)
        let store = TestStore(initialState: ServerList.State()) {
            ServerList()
        }

        await store.send(\.view.chosen, .saved(Self.homelab.id)) {
            $0.$chosenServerID.withLock { $0 = Self.homelab.id.uuidString }
        }

        #expect(store.state.chosenServer == Server(saved: Self.homelab))
    }

    /// The deleted server was the chosen one: the next run goes back to Automatic.
    @Test func deletingTheChosenServerChoosesAutomatic() async throws {
        try await insert(Self.homelab)
        let state = ServerList.State()
        state.$chosenServerID.withLock { $0 = Self.homelab.id.uuidString }
        let store = TestStore(initialState: state) {
            ServerList()
        }

        await store.send(\.view.deleteTapped, Self.homelab.id) {
            $0.$chosenServerID.withLock { $0 = nil }
        }
        await store.finish()

        #expect(try await rows().isEmpty)
    }

    /// Chosen on another device, say, and gone here: the run must not look for it.
    @Test func aChoiceWhoseServerIsGoneCountsAsAutomatic() {
        let state = ServerList.State()
        state.$chosenServerID.withLock { $0 = Self.homelab.id.uuidString }

        #expect(state.choice == .automatic)
        #expect(state.chosenServer == nil)
    }

    @Test func theFreeVersionAddsUpToItsLimit() async {
        let store = TestStore(initialState: ServerList.State()) {
            ServerList()
        }

        await store.send(\.view.addTapped) {
            $0.form = ServerForm.State()
        }
    }

    @Test func pastTheFreeLimitAddingOpensThePaywall() async throws {
        try await insert(Self.homelab)
        let store = TestStore(initialState: ServerList.State()) {
            ServerList()
        }

        await store.send(\.view.addTapped) {
            $0.paywall = Paywall.State(reason: .savedServers)
        }
    }

    @Test func proAddsPastTheFreeLimit() async throws {
        try await insert(Self.homelab)
        @Shared(.isPro) var isPro
        $isPro.withLock { $0 = true }
        let store = TestStore(initialState: ServerList.State()) {
            ServerList()
        }

        await store.send(\.view.addTapped) {
            $0.form = ServerForm.State()
        }
    }

    // MARK: - Support

    private func insert(_ server: SavedServer) async throws {
        try await database.write { db in
            try SavedServer.insert { server }.execute(db)
        }
    }

    private func rows() async throws -> [SavedServer] {
        try await database.read { db in
            try SavedServer.all.fetchAll(db)
        }
    }
}
