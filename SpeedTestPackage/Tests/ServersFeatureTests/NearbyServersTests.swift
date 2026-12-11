//
//  NearbyServersTests.swift
//  ServersFeatureTests
//
//  Created by Premysl Vlcek on 11.12.2026.
//

import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Persistence
import SpeedTestKit
import Testing
import TestSupport

@testable import ServersFeature

/// Nearby devices in the server list, against a browser the test drives. Finding them is `NearbyBrowser`'s; these
/// check when the list looks, and what a picked device means for the next run.
@MainActor
@Suite(.mainSerialExecutor, .dependency(\.defaultDatabase, AppDatabase.inMemory()))
struct NearbyServersTests {
    static let mac = NearbyServer(name: "Studio Mac", host: "studio.local", port: 5201)
    static let iPad = NearbyServer(name: "iPad", host: "ipad.local", port: 5202)

    /// Until the user asks, the list doesn't look, so the local network prompt never comes on its own.
    @Test func theListDoesNotLookUntilAsked() async {
        let store = TestStore(initialState: ServerList.State()) {
            ServerList()
        }

        await store.send(\.view.task)
    }

    /// Asked once, the list looks whenever it's on screen; a picked device is what the next run measures, until it
    /// goes away.
    @Test func aFoundDeviceCanBePickedUntilItGoes() async {
        let (devices, found) = AsyncThrowingStream.makeStream(of: [NearbyServer].self, throwing: (any Error).self)
        let store = TestStore(initialState: ServerList.State()) {
            ServerList()
        } withDependencies: {
            $0.nearbyBrowser.browse = { devices }
        }

        let browsing = await store.send(\.view.findNearbyTapped) {
            $0.$findsNearby.withLock { $0 = true }
            $0.nearbyStatus = .searching
        }
        found.yield([Self.iPad, Self.mac])
        await store.receive(\.nearbyFound) {
            $0.nearby = [Self.iPad, Self.mac]
        }
        await store.send(\.view.chosen, .nearby(Self.mac.name)) {
            $0.nearbyChoice = Self.mac.name
        }
        #expect(store.state.chosenServer == Server(nearby: Self.mac))
        #expect(store.state.choiceName == Self.mac.name)
        found.yield([Self.iPad])
        await store.receive(\.nearbyFound) {
            $0.nearby = [Self.iPad]
        }
        #expect(store.state.choice == .automatic)
        #expect(store.state.chosenServer == nil)
        await browsing.cancel()
    }

    /// Picking a nearby device forgets the remembered saved one, so the next launch starts on Automatic; picking a
    /// saved one drops the nearby choice.
    @Test func aNearbyChoiceIsNotRemembered() async {
        var state = ServerList.State()
        state.$chosenServerID.withLock { $0 = UUID(1).uuidString }
        state.nearby = [Self.mac]
        let store = TestStore(initialState: state) {
            ServerList()
        }

        await store.send(\.view.chosen, .nearby(Self.mac.name)) {
            $0.$chosenServerID.withLock { $0 = nil }
            $0.nearbyChoice = Self.mac.name
        }
        await store.send(\.view.chosen, .automatic) {
            $0.nearbyChoice = nil
        }
    }

    @Test func aDeniedLocalNetworkIsShown() async {
        @Shared(.findsNearby) var findsNearby = false
        $findsNearby.withLock { $0 = true }
        let (denied, browser) = AsyncThrowingStream.makeStream(of: [NearbyServer].self, throwing: (any Error).self)
        browser.finish(throwing: NearbyError.localNetworkDenied)
        let store = TestStore(initialState: ServerList.State()) {
            ServerList()
        } withDependencies: {
            $0.nearbyBrowser.browse = { denied }
        }

        await store.send(\.view.task) {
            $0.nearbyStatus = .searching
        }
        await store.receive(\.nearbyResponse) {
            $0.nearbyStatus = .denied
        }
    }
}
