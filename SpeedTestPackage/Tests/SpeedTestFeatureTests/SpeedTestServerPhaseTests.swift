//
//  SpeedTestServerPhaseTests.swift
//  SpeedTestFeatureTests
//
//  Created by Premysl Vlcek on 01.10.2026.
//

import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import ICMP
import Persistence
import ProFeature
import SpeedTestKit
import SQLiteData
import SwiftUI
import Testing
import TestSupport

@testable import HistoryFeature
@testable import ServersFeature
@testable import SpeedTestFeature

/// From Start to the chosen server: load the catalog (after locating, when the run does), ping each host once, choose, start the download. The
/// selection rules themselves are `ServerSelector`'s (ServerSelectorTests); these tests check that the reducer drives
/// the steps.
@MainActor
@Suite(.mainSerialExecutor, .dependency(\.defaultDatabase, AppDatabase.inMemory())) struct SpeedTestServerPhaseTests {
    /// The locator is left unimplemented: a run that doesn't locate never asks.
    @Test func startLoadsPingsChoosesTheFastestAndStartsOnItsFirstPort() async {
        let catalog = RunFakes.Catalog()
        let pings = RunFakes.Pings()
        let meter = RunFakes.Meter([.samplesThenWait([])])
        let store = TestStore(initialState: SpeedTest.State()) {
            SpeedTest()
        } withDependencies: {
            $0.serverCatalog = catalog.client
            $0.clientIPLookup = RunFakes.clientIPLookup()
            $0.pingService = pings.client
            // The run goes on to measure; these tests stop it there.
            $0.transferMeter = meter.client
        }
        let candidates = Fixtures.candidates
        var pinged = IdentifiedArray(uniqueElements: candidates)

        await store.send(\.view.startStopTapped) {
            $0.phase = .fetchingServers
        }
        await store.receive(\.serversLoaded) {
            $0.candidates = IdentifiedArray(uniqueElements: candidates)
            $0.phase = .pinging
        }
        await store.receive(\.clientIPResponse.success) {
            $0.clientIP = Fixtures.clientIP
        }

        // One ping per distinct host, in the catalog's order, applied to every entry of that host: the two Prague
        // ranges share one.
        let hosts = [
            "frankfurt.example.invalid",
            "amsterdam.example.invalid",
            "homelab.example.invalid",
            "prague.example.invalid",
            "vienna.example.invalid"
        ]
        for (index, host) in hosts.enumerated() {
            let result = Fixtures.pingResult(forHost: host) ?? .noReply(sent: 5)
            for candidate in candidates where candidate.server.host == host {
                pinged[id: candidate.id]?.ping = .finished(result)
            }
            let isLast = index == hosts.count - 1
            await store.receive(\.pinged) { [pinged] in
                $0.candidates = pinged
                if isLast {
                    $0.order = Self.order(pinged.elements)
                    let fastest = $0.order[0]
                    $0.selection = SpeedTest.Selection(
                        server: fastest.server,
                        port: fastest.server.ports.lowerBound,
                        ping: fastest.pingResult,
                        reason: .lowestPing
                    )
                    $0.phase = .connecting(.download)
                }
            }
        }
        await store.send(\.view.startStopTapped) {
            $0.phase = .interrupted(.stopped)
        }

        #expect(store.state.selection?.server.name == "Demo Prague")
        #expect(pings.hosts.value == hosts)
        #expect(catalog.loads.value == 1)
        #expect(meter.starts.value == [
            RunFakes.Meter.Start(host: "prague.example.invalid", port: 5201, direction: .download)
        ])
    }

    @Test func whenNoHostRepliesTheChoiceIsMarkedICMPBlocked() async throws {
        let server = try #require(Fixtures.servers.first { $0.name == "Demo Vienna" })
        let store = TestStore(initialState: SpeedTest.State()) {
            SpeedTest()
        } withDependencies: {
            $0.serverCatalog = RunFakes.Catalog([server]).client
            $0.clientIPLookup = RunFakes.clientIPLookup()
            $0.pingService = RunFakes.Pings().client
            // The run goes on to measure; these tests stop it there.
            $0.transferMeter = RunFakes.Meter([.samplesThenWait([])]).client
        }
        store.exhaustivity = .off

        await store.send(\.view.startStopTapped)
        await store.receive(\.pinged)

        #expect(store.state.selection?.reason == .icmpBlocked)
        #expect(store.state.selection?.ping == .noReply(sent: 5))
        await store.send(\.view.startStopTapped)
    }

    @Test func anEmptyCatalogFails() async {
        let store = TestStore(initialState: SpeedTest.State()) {
            SpeedTest()
        } withDependencies: {
            $0.serverCatalog = RunFakes.Catalog([]).client
            $0.clientIPLookup = RunFakes.clientIPLookup()
        }

        await store.send(\.view.startStopTapped) {
            $0.phase = .fetchingServers
        }
        await store.receive(\.serversLoaded) {
            $0.phase = .failed(.noServers)
        }
        await store.receive(\.clientIPResponse.success) {
            $0.clientIP = Fixtures.clientIP
        }
    }

    /// A run that locates the device does so first, and keeps the outcome for the notes.
    @Test func aRunThatLocatesTheDeviceDoesSoBeforeLoadingTheServers() async {
        let store = TestStore(initialState: SpeedTest.State()) {
            SpeedTest(locatesDevice: true)
        } withDependencies: {
            $0.locator = RunFakes.locator(.notAuthorized)
            $0.serverCatalog = RunFakes.Catalog([]).client
            $0.clientIPLookup = RunFakes.clientIPLookup()
        }

        await store.send(\.view.startStopTapped) {
            $0.phase = .locating
        }
        await store.receive(\.located) {
            $0.location = .notAuthorized
            $0.phase = .fetchingServers
        }
        await store.receive(\.clientIPResponse.success) {
            $0.clientIP = Fixtures.clientIP
        }
        await store.receive(\.serversLoaded) {
            $0.phase = .failed(.noServers)
        }
    }

    /// A picked saved server is the only one the run pings and measures; the hosted list isn't loaded (the catalog
    /// is left unimplemented).
    @Test func aPickedSavedServerIsMeasuredWithoutTheCatalog() async throws {
        @Dependency(\.defaultDatabase) var database
        let homelab = SavedServer(id: UUID(1), name: "Homelab", host: "homelab.example.invalid", port: 5201)
        try await database.write { db in
            try SavedServer.insert { homelab }.execute(db)
        }
        let state = SpeedTest.State()
        state.servers.$chosenServerID.withLock { $0 = homelab.id.uuidString }
        let pings = RunFakes.Pings()
        let meter = RunFakes.Meter([.samplesThenWait([])])
        let store = TestStore(initialState: state) {
            SpeedTest()
        } withDependencies: {
            $0.clientIPLookup = RunFakes.clientIPLookup()
            $0.pingService = pings.client
            $0.transferMeter = meter.client
        }
        store.exhaustivity = .off

        await store.send(\.view.startStopTapped)
        await store.receive(\.pinged)
        await store.send(\.view.startStopTapped)

        #expect(store.state.selection?.server == Server(saved: homelab))
        #expect(pings.hosts.value == [homelab.host])
        #expect(meter.starts.value == [RunFakes.Meter.Start(host: homelab.host, port: 5201, direction: .download)])
    }

    /// The address is extra information: a lookup that fails changes nothing and the run carries on.
    @Test func aFailedIPLookupLeavesTheRunAlone() async {
        let store = TestStore(initialState: SpeedTest.State()) {
            SpeedTest()
        } withDependencies: {
            $0.serverCatalog = RunFakes.Catalog([]).client
            $0.clientIPLookup = RunFakes.clientIPLookup(.failure(URLError(.timedOut)))
        }

        await store.send(\.view.startStopTapped) {
            $0.phase = .fetchingServers
        }
        await store.receive(\.serversLoaded) {
            $0.phase = .failed(.noServers)
        }
        await store.receive(\.clientIPResponse.failure)
    }

    #if os(iOS)
        @Test func goingToTheBackgroundInterruptsTheRun() async {
            let store = TestStore(initialState: SpeedTest.State()) {
                SpeedTest()
            } withDependencies: {
                $0.serverCatalog = RunFakes.Catalog().client
                $0.clientIPLookup = RunFakes.clientIPLookup()
                $0.pingService = RunFakes.pingUntilCancelled
            }
            store.exhaustivity = .off(showSkippedAssertions: false)

            await store.send(\.view.startStopTapped)
            await store.receive(\.serversLoaded)
            await store.send(\.view.scenePhaseChanged, .background)

            #expect(store.state.phase == .interrupted(.background))
        }
    #endif

    /// Control Center and the location prompt make the scene inactive; neither may stop a run. On the Mac even
    /// the background doesn't.
    @Test func becomingInactiveDoesNotInterrupt() async {
        let store = TestStore(initialState: SpeedTest.State()) {
            SpeedTest()
        } withDependencies: {
            $0.serverCatalog = RunFakes.Catalog().client
            $0.clientIPLookup = RunFakes.clientIPLookup()
            $0.pingService = RunFakes.pingUntilCancelled
        }
        store.exhaustivity = .off(showSkippedAssertions: false)

        await store.send(\.view.startStopTapped)
        await store.receive(\.serversLoaded)
        await store.send(\.view.scenePhaseChanged, .inactive)
        #if os(macOS)
            await store.send(\.view.scenePhaseChanged, .background)
        #endif

        #expect(store.state.phase == .pinging)
        await store.send(\.view.startStopTapped)
    }

    @Test func retryAfterAFailureRunsAgain() async {
        let catalog = RunFakes.Catalog([])
        let store = TestStore(initialState: SpeedTest.State()) {
            SpeedTest()
        } withDependencies: {
            $0.serverCatalog = catalog.client
            $0.clientIPLookup = RunFakes.clientIPLookup()
        }
        store.exhaustivity = .off(showSkippedAssertions: false)
        await store.send(\.view.startStopTapped)
        await store.receive(\.serversLoaded)

        await store.send(\.view.retryTapped) {
            $0.phase = .fetchingServers
            $0.clientIP = nil
        }
        await store.receive(\.serversLoaded)

        #expect(store.state.phase == .failed(.noServers))
        #expect(catalog.loads.value == 2)
    }

    /// The screen follows the App Store's answer: Pro bought elsewhere, or refunded, shows up while it's open, and
    /// iCloud sync follows Pro (the switch is on by default).
    @Test func theScreenAndSyncFollowTheProEntitlement() async {
        let (entitlement, continuation) = AsyncStream.makeStream(of: Bool.self)
        let sync = RunFakes.Sync()
        let store = TestStore(initialState: SpeedTest.State()) {
            SpeedTest()
        } withDependencies: {
            $0.purchaseClient.entitlement = { entitlement }
            $0.cloudSync = sync.client
        }

        let task = await store.send(\.view.task)
        await store.receive(\.syncSettingsChanged)
        continuation.yield(true)
        await store.receive(\.entitlementChanged) {
            $0.$isPro.withLock { $0 = true }
        }
        await store.receive(\.syncSettingsChanged)
        continuation.yield(false)
        await store.receive(\.entitlementChanged) {
            $0.$isPro.withLock { $0 = false }
        }
        await store.receive(\.syncSettingsChanged)
        await task.cancel()

        #expect(sync.calls.value == [.stop, .start, .stop])
    }

    /// With Pro, the switch in Options turns sync off and on again.
    @Test func syncFollowsTheSwitch() async {
        @Shared(.syncsWithICloud) var syncsWithICloud
        let state = SpeedTest.State()
        state.$isPro.withLock { $0 = true }
        let sync = RunFakes.Sync()
        let store = TestStore(initialState: state) {
            SpeedTest()
        } withDependencies: {
            $0.purchaseClient.entitlement = { AsyncStream { _ in } }
            $0.cloudSync = sync.client
        }

        let task = await store.send(\.view.task)
        await store.receive(\.syncSettingsChanged)
        $syncsWithICloud.withLock { $0 = false }
        await store.receive(\.syncSettingsChanged)
        $syncsWithICloud.withLock { $0 = true }
        await store.receive(\.syncSettingsChanged)
        await task.cancel()

        #expect(sync.calls.value == [.start, .stop, .start])
    }

    @Test func theProButtonOpensThePaywall() async {
        let store = TestStore(initialState: SpeedTest.State()) {
            SpeedTest()
        }

        await store.send(\.view.proTapped) {
            $0.paywall = Paywall.State()
        }
    }

    /// A finished run's Stream Details: the paywall without Pro, the run's streams with it.
    @Test(arguments: [false, true])
    func streamDetailsNeedPro(isPro: Bool) async throws {
        let streams = [StreamStat(mbps: 240, retransmits: 2)]
        let server = try #require(Fixtures.candidates.first).server
        var state = SpeedTest.State()
        state.selection = SpeedTest.Selection(server: server, port: 5201, ping: nil, reason: .lowestPing)
        state.download = TransferResult(lastSample: RunFakes.download1, wasPartial: false)
        state.downloadStreams = streams
        state.phase = .finished
        state.finishedAt = Date(timeIntervalSince1970: 1_790_900_000)
        state.$isPro.withLock { $0 = isPro }
        let store = TestStore(initialState: state) {
            SpeedTest()
        }

        await store.send(\.view.detailsTapped) {
            if isPro {
                $0.details = StreamDetails.State(
                    serverName: server.name,
                    date: Date(timeIntervalSince1970: 1_790_900_000),
                    download: streams,
                    upload: []
                )
            } else {
                $0.paywall = Paywall.State(reason: .streamDetails)
            }
        }
    }

    @Test func theUploadSwitchChangesTheRememberedSetting() async {
        let store = TestStore(initialState: SpeedTest.State()) {
            SpeedTest()
        }

        await store.send(\.view.uploadToggled, true) {
            $0.$measuresUpload.withLock { $0 = true }
        }
    }

    @Test func theUploadSwitchIsIgnoredDuringARun() async {
        var state = SpeedTest.State()
        state.phase = .pinging
        let store = TestStore(initialState: state) {
            SpeedTest()
        }

        await store.send(\.view.uploadToggled, true)
    }

    @Test func openSettingsOpensTheSettingsURL() async {
        let opened = LockIsolated<URL?>(nil)
        let store = TestStore(initialState: SpeedTest.State()) {
            SpeedTest()
        } withDependencies: {
            $0.openURL = OpenURLEffect { url in
                opened.setValue(url)
                return true
            }
        }

        await store.send(\.view.openSettingsTapped)

        #expect(opened.value == SpeedTest.settingsURL)
    }

    /// The fallback order the reducer is expected to keep: the selector's, with the standard reply threshold.
    private static func order(_ candidates: [Candidate]) -> [Candidate] {
        ServerSelector.order(candidates, minimumReplies: SpeedTestConfiguration.standard.minimumReplies)
    }
}
