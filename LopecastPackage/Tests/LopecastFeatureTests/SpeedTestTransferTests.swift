//
//  SpeedTestTransferTests.swift
//  LopecastFeatureTests
//
//  Created by Premysl Vlcek on 01.10.2026.
//

import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import HistoryFeature
import ICMP
import LopecastKit
import Persistence
import SQLiteData
import Testing
import TestSupport

@testable import LopecastFeature

/// From the chosen server to the end of the run: download, upload, failover and interruptions. Each test starts with
/// the last ping, which chooses the server; how the meter decides that a transfer failed or was interrupted is
/// TransferMeter's (its tests).
@MainActor
@Suite(.mainSerialExecutor, .dependency(\.defaultDatabase, AppDatabase.inMemory())) struct SpeedTestTransferTests {
    typealias Start = RunFakes.Meter.Start

    let download1 = RunFakes.download1
    let download2 = RunFakes.download2
    let upload1 = RunFakes.upload1

    /// Each transfer's streams arrive after its samples and are saved with the run.
    @Test func aRunMeasuresDownloadThenUploadOnTheSamePort() async throws {
        let meter = RunFakes.Meter([
            .samplesThenStreams([download1, download2], Self.downloadStreams),
            .samplesThenStreams([upload1], Self.uploadStreams)
        ])
        var state = try Self.beforeTheLastPing()
        state.clientIP = Fixtures.clientIP
        let history = RunFakes.History()
        let store = Self.store(state, meter, history: history)

        try await Self.lastPing(store)
        await store.receive(\.sampled) {
            $0.downloadSamples = [download1]
            $0.phase = .downloading
        }
        await store.receive(\.sampled) {
            $0.downloadSamples = [download1, download2]
        }
        await store.receive(\.streamsMeasured) {
            $0.downloadStreams = Self.downloadStreams
        }
        await store.receive(\.transferResponse) {
            $0.download = TransferResult(lastSample: download2, wasPartial: false)
            $0.phase = .connecting(.upload)
        }
        await store.receive(\.sampled) {
            $0.uploadSamples = [upload1]
            $0.phase = .uploading
        }
        await store.receive(\.streamsMeasured) {
            $0.uploadStreams = Self.uploadStreams
        }
        await store.receive(\.transferResponse) {
            $0.upload = TransferResult(lastSample: upload1, wasPartial: false)
            $0.phase = .finished
            $0.finishedAt = Self.now
        }

        #expect(meter.starts.value == [
            Start(host: Self.prague, port: 5201, direction: .download),
            Start(host: Self.prague, port: 5201, direction: .upload)
        ])
        #expect(await history.saved(store) == [
            HistoryEntry(
                id: UUID(0),
                recordedAt: Self.now,
                serverName: "Demo Prague",
                serverHost: Self.prague,
                pingMilliseconds: Fixtures.pingResult(forHost: Self.prague)?.median?.inMilliseconds,
                downloadMbps: download2.averageMbps,
                uploadMbps: upload1.averageMbps,
                ipAddress: Fixtures.clientIP.address,
                ipProvider: Fixtures.clientIP.provider,
                downloadStreams: Self.downloadStreams,
                uploadStreams: Self.uploadStreams,
                jitterMilliseconds: Fixtures.pingResult(forHost: Self.prague)?.jitter?.inMilliseconds
            )
        ])
    }

    /// From the first byte the server is pinged under load; Stop ends the pings with the transfer.
    @Test func theServerIsPingedFromTheFirstByteUntilStop() async throws {
        let replies = [
            PingReply(sentAt: .zero, rtt: .milliseconds(40)),
            PingReply(sentAt: .milliseconds(250), rtt: nil)
        ]
        let pings = RunFakes.Pings(loaded: replies, waits: true)
        let meter = RunFakes.Meter([.samplesThenWait([download1])])
        let store = try Self.store(Self.beforeTheLastPing(measuresUpload: false), meter, pings: pings)

        try await Self.lastPing(store)
        await store.receive(\.sampled) {
            $0.downloadSamples = [download1]
            $0.phase = .downloading
        }
        await store.receive(\.loadedPinged) {
            $0.downloadPings = [replies[0]]
        }
        await store.receive(\.loadedPinged) {
            $0.downloadPings = replies
        }
        await store.send(\.view.startStopTapped) {
            $0.download = TransferResult(lastSample: download1, wasPartial: true)
            $0.phase = .interrupted(.stopped)
        }

        #expect(try pings.loadedHosts.value == [Self.order[0].server.host])
        #expect(pings.loadedStreamsEnded.value == 1)
    }

    /// The pings end with their transfer, not with the run, even when the transfer ends before they've started.
    @Test func thePingsEndWithTheTransfer() async throws {
        let pings = RunFakes.Pings(loaded: [PingReply(sentAt: .zero, rtt: .milliseconds(40))], waits: true)
        let meter = RunFakes.Meter([.samples([download1])])
        let store = try Self.store(Self.beforeTheLastPing(measuresUpload: false), meter, pings: pings)
        store.exhaustivity = .off

        try await Self.lastPing(store)
        await store.finish()
        await store.skipReceivedActions()

        #expect(store.state.phase == .finished)
        #expect(pings.loadedStreamsEnded.value == 1)
    }

    /// The history keeps each transfer's median ping under load; lost pings don't count.
    @Test func aRunSavesItsPingUnderLoad() throws {
        var state = SpeedTest.State.finishedFixture
        state.downloadPings = [
            PingReply(sentAt: .zero, rtt: .milliseconds(40)),
            PingReply(sentAt: .milliseconds(250), rtt: nil),
            PingReply(sentAt: .milliseconds(500), rtt: .milliseconds(60))
        ]
        state.uploadPings = [PingReply(sentAt: .zero, rtt: .milliseconds(90))]

        let entry = try #require(state.historyEntry(id: UUID(0), date: Self.now))

        #expect(entry.downloadPingMilliseconds == 50)
        #expect(entry.uploadPingMilliseconds == 90)
    }

    /// A reply already on its way when the transfer ends isn't counted.
    @Test func aPingAfterItsTransferIsDropped() async {
        var state = SpeedTest.State()
        state.phase = .finished
        let store = TestStore(initialState: state) {
            SpeedTest()
        }

        await store.send(.loadedPinged(.download, PingReply(sentAt: .seconds(15), rtt: .milliseconds(40))))
    }

    /// The brief's test: download only. Upload is an opt-in extra.
    @Test func withUploadOffTheRunEndsAfterTheDownload() async throws {
        let meter = RunFakes.Meter([.samples([download1])])
        let history = RunFakes.History()
        let store = try Self.store(Self.beforeTheLastPing(measuresUpload: false), meter, history: history)

        try await Self.lastPing(store)
        await store.receive(\.sampled) {
            $0.downloadSamples = [download1]
            $0.phase = .downloading
        }
        await store.receive(\.transferResponse) {
            $0.download = TransferResult(lastSample: download1, wasPartial: false)
            $0.phase = .finished
            $0.finishedAt = Self.now
        }

        #expect(meter.starts.value.map(\.direction) == [.download])
        #expect(await history.saved(store).map(\.uploadMbps) == [nil])
    }

    /// The chosen server sends nothing: the run moves to the next host in the order, the homelab, and carries on
    /// there. Prague's second range is passed over: it's the host that just failed.
    @Test func aServerThatNeverStartsIsReplacedByAnotherHost() async throws {
        let meter = RunFakes.Meter([.samples([], then: .transferFailed), .samples([download1]), .samples([upload1])])
        let store = try Self.store(Self.beforeTheLastPing(), meter)
        let homelab = try #require(Self.order.first { $0.server.name == "Homelab" })

        try await Self.lastPing(store)
        await store.receive(\.transferResponse) {
            $0.selection = SpeedTest.Selection(
                server: homelab.server,
                port: 5201,
                ping: homelab.pingResult,
                reason: .failover
            )
            $0.hasChangedHost = true
        }
        await store.receive(\.sampled) {
            $0.downloadSamples = [download1]
            $0.phase = .downloading
        }
        await store.receive(\.transferResponse) {
            $0.download = TransferResult(lastSample: download1, wasPartial: false)
            $0.phase = .connecting(.upload)
        }
        await store.receive(\.sampled) {
            $0.uploadSamples = [upload1]
            $0.phase = .uploading
        }
        await store.receive(\.transferResponse) {
            $0.upload = TransferResult(lastSample: upload1, wasPartial: false)
            $0.phase = .finished
            $0.finishedAt = Self.now
        }

        #expect(meter.starts.value.map(\.host) == [Self.prague, homelab.server.host, homelab.server.host])
    }

    /// iperf3 runs one test per port: a busy port moves on to the next one of the same server, and the run keeps its
    /// one change of host.
    @Test func aBusyPortMovesToTheNextPort() async throws {
        let meter = RunFakes.Meter([.samples([], then: .serverBusy), .samples([download1])])
        let store = try Self.store(Self.beforeTheLastPing(measuresUpload: false), meter)
        let prague = try #require(Self.order.first)

        try await Self.lastPing(store)
        await store.receive(\.transferResponse) {
            $0.selection = SpeedTest.Selection(
                server: prague.server,
                port: 5202,
                ping: prague.pingResult,
                reason: .lowestPing
            )
        }
        await store.receive(\.sampled) {
            $0.downloadSamples = [download1]
            $0.phase = .downloading
        }
        await store.receive(\.transferResponse) {
            $0.download = TransferResult(lastSample: download1, wasPartial: false)
            $0.phase = .finished
            $0.finishedAt = Self.now
        }

        #expect(meter.starts.value.map(\.port) == [5201, 5202])
    }

    @Test func theHostChangesOnlyOnce() async throws {
        let meter = RunFakes.Meter([.samples([], then: .transferFailed), .samples([], then: .transferFailed)])
        // Amsterdam comes after the homelab, so a second change of host would have somewhere to go.
        let store = try Self.store(Self.beforeTheLastPing(), meter)
        store.exhaustivity = .off(showSkippedAssertions: false)

        try await store.send(Self.lastPingAction)
        await store.receive(\.transferResponse)
        await store.receive(\.transferResponse)

        #expect(store.state.phase == .failed(.transferFailed))
        #expect(meter.starts.value.count == 2)
    }

    /// A server with one port and no other host to go to: the run ends saying the server is busy, not that it failed.
    @Test func aBusyServerWithNowhereElseToGoEndsBusy() async throws {
        let homelab = try #require(Fixtures.candidates.first { $0.server.name == "Homelab" })
        var state = SpeedTest.State()
        state.candidates = [homelab]
        state.phase = .pinging
        let meter = RunFakes.Meter([.samples([], then: .serverBusy)])
        let store = Self.store(state, meter)
        store.exhaustivity = .off(showSkippedAssertions: false)

        await store.send(.pinged(host: homelab.server.host, .noReply(sent: 5)))
        await store.receive(\.transferResponse)

        #expect(store.state.phase == .failed(.serverBusy))
        #expect(meter.starts.value.count == 1)
    }

    @Test func anOfflineDeviceFailsWithoutFailover() async throws {
        let meter = RunFakes.Meter([.samples([], then: .offline)])
        let store = try Self.store(Self.beforeTheLastPing(), meter)

        try await Self.lastPing(store)
        await store.receive(\.transferResponse) {
            $0.phase = .failed(.offline)
        }

        #expect(meter.starts.value.count == 1)
    }

    @Test(arguments: [
        (SpeedTestError.connectionLost, SpeedTest.Interruption.connectionLost),
        (.networkChanged, .networkChanged)
    ])
    func anInterruptedDownloadKeepsAPartialResult(
        error: SpeedTestError,
        reason: SpeedTest.Interruption
    ) async throws {
        let meter = RunFakes.Meter([.samples([download1], then: error)])
        let store = try Self.store(Self.beforeTheLastPing(), meter)

        try await Self.lastPing(store)
        await store.receive(\.sampled) {
            $0.downloadSamples = [download1]
            $0.phase = .downloading
        }
        await store.receive(\.transferResponse) {
            $0.download = TransferResult(lastSample: download1, wasPartial: true)
            $0.phase = .interrupted(reason)
        }
    }

    @Test func anInterruptedUploadKeepsTheDownload() async throws {
        let meter = RunFakes.Meter([.samples([download1]), .samples([upload1], then: .connectionLost)])
        let store = try Self.store(Self.beforeTheLastPing(), meter)
        store.exhaustivity = .off(showSkippedAssertions: false)

        try await store.send(Self.lastPingAction)
        await store.receive(\.transferResponse)
        await store.receive(\.sampled)
        await store.receive(\.transferResponse)

        #expect(store.state.download == TransferResult(lastSample: download1, wasPartial: false))
        #expect(store.state.upload == TransferResult(lastSample: upload1, wasPartial: true))
        #expect(store.state.phase == .interrupted(.connectionLost))
    }

    @Test func anUploadThatCannotStartStillFinishes() async throws {
        let meter = RunFakes.Meter([.samples([download1]), .samples([], then: .transferFailed)])
        let history = RunFakes.History()
        let store = try Self.store(Self.beforeTheLastPing(), meter, history: history)
        store.exhaustivity = .off(showSkippedAssertions: false)

        try await store.send(Self.lastPingAction)
        await store.receive(\.transferResponse)
        await store.receive(\.transferResponse)

        #expect(store.state.isUploadUnavailable)
        #expect(store.state.upload == nil)
        #expect(store.state.phase == .finished)
        #expect(await history.saved(store).map(\.uploadMbps) == [nil])
    }

    @Test func stopDuringTheDownloadKeepsAPartialAverage() async throws {
        let meter = RunFakes.Meter([.samplesThenWait([download1])])
        let history = RunFakes.History()
        let store = try Self.store(Self.beforeTheLastPing(), meter, history: history)

        try await Self.lastPing(store)
        await store.receive(\.sampled) {
            $0.downloadSamples = [download1]
            $0.phase = .downloading
        }
        await store.send(\.view.startStopTapped) {
            $0.download = TransferResult(lastSample: download1, wasPartial: true)
            $0.phase = .interrupted(.stopped)
        }

        // Only finished runs are kept.
        #expect(await history.saved(store).isEmpty)
    }

    @Test func stopDuringTheUploadKeepsTheDownloadAndAPartialUpload() async throws {
        let meter = RunFakes.Meter([.samples([download1]), .samplesThenWait([upload1])])
        let store = try Self.store(Self.beforeTheLastPing(), meter)
        store.exhaustivity = .off(showSkippedAssertions: false)

        try await store.send(Self.lastPingAction)
        await store.receive(\.transferResponse)
        await store.receive(\.sampled)
        await store.send(\.view.startStopTapped)

        #expect(store.state.download == TransferResult(lastSample: download1, wasPartial: false))
        #expect(store.state.upload == TransferResult(lastSample: upload1, wasPartial: true))
        #expect(store.state.phase == .interrupted(.stopped))
    }

    /// Stop, then Start straight away, starts a clean new run.
    @Test func stopThenStartRunsAgainFromAClearScreen() async throws {
        let meter = RunFakes.Meter([.samplesThenWait([download1])])
        let store = try Self.store(Self.beforeTheLastPing(), meter) {
            $0.serverCatalog = RunFakes.Catalog([]).client
            $0.clientIPLookup = RunFakes.clientIPLookup()
        }
        store.exhaustivity = .off(showSkippedAssertions: false)
        try await store.send(Self.lastPingAction)
        await store.receive(\.sampled)
        await store.send(\.view.startStopTapped)

        store.exhaustivity = .on
        await store.send(\.view.startStopTapped) {
            $0 = SpeedTest.State()
            $0.phase = .fetchingServers
        }
        await store.receive(\.serversLoaded) {
            $0.phase = .failed(.noServers)
        }
        await store.receive(\.clientIPResponse.success) {
            $0.clientIP = Fixtures.clientIP
        }
    }

    /// The options are fixed at Start: with Pro the stored ones, and the run measures every direction with them.
    @Test func proRunsWithTheStoredOptions() async throws {
        let options = TestOptions(streams: 8, downloadSeconds: 30, uploadSeconds: 20)
        let meter = RunFakes.Meter([.samples([download1]), .samples([upload1])])
        try Self.storeOptions(options)
        var state = try Self.beforeTheLastPing()
        state.$isPro.withLock { $0 = true }
        state.runOptions = state.nextRunOptions
        let store = Self.store(state, meter)
        store.exhaustivity = .off(showSkippedAssertions: false)

        try await store.send(Self.lastPingAction)
        await store.finish()

        #expect(meter.options.value == [options, options])
    }

    /// Options stored while Pro (and refunded since) don't apply to a free run.
    @Test func aFreeRunUsesTheStandardOptions() async throws {
        try Self.storeOptions(TestOptions(streams: 8, downloadSeconds: 30, uploadSeconds: 20))
        let store = Self.store(SpeedTest.State(), RunFakes.Meter([])) {
            $0.serverCatalog = RunFakes.Catalog([]).client
            $0.clientIPLookup = RunFakes.clientIPLookup()
        }
        store.exhaustivity = .off(showSkippedAssertions: false)

        await store.send(\.view.startStopTapped)

        #expect(store.state.runOptions == .standard)
    }

    @Test func proStartsWithTheStoredOptions() async throws {
        let options = TestOptions(streams: 2, downloadSeconds: 45, uploadSeconds: 10)
        try Self.storeOptions(options)
        let store = Self.store(SpeedTest.State(), RunFakes.Meter([])) {
            $0.serverCatalog = RunFakes.Catalog([]).client
            $0.clientIPLookup = RunFakes.clientIPLookup()
        }
        store.state.$isPro.withLock { $0 = true }
        store.exhaustivity = .off(showSkippedAssertions: false)

        await store.send(\.view.startStopTapped)

        #expect(store.state.runOptions == options)
    }

    // MARK: - Support

    /// The options as the Options sheet stores them, in the test's database.
    static func storeOptions(_ options: TestOptions) throws {
        @Dependency(\.defaultDatabase) var database
        try database.write { db in
            try StoredTestOptions.upsert { StoredTestOptions(options) }.execute(db)
        }
    }

    static let downloadStreams = [StreamStat(mbps: 240, retransmits: 2), StreamStat(mbps: 220, retransmits: 0)]
    static let uploadStreams = [StreamStat(mbps: 50, retransmits: nil), StreamStat(mbps: 46, retransmits: nil)]

    static let prague = "prague.example.invalid"

    /// Prague's two ranges (one host), the homelab and Amsterdam, in the order the run will rank them. The homelab and
    /// Amsterdam have answered; Prague's answer is the last ping, which `lastPing` sends.
    private static var order: [Candidate] {
        get throws {
            let pinged = IdentifiedArray(uniqueElements: Fixtures.candidates.map { candidate in
                var candidate = candidate
                candidate.ping = .finished(Fixtures.pingResult(forHost: candidate.server.host) ?? .noReply(sent: 5))
                return candidate
            })
            return try ["Demo Prague", "Demo Prague 2", "Homelab", "Demo Amsterdam"].map { name in
                try #require(pinged.first { $0.server.name == name })
            }
        }
    }

    private static var lastPingAction: SpeedTest.Action {
        get throws {
            try .pinged(host: prague, #require(Fixtures.pingResult(forHost: prague)))
        }
    }

    /// Pinging, with every host but Prague answered.
    private static func beforeTheLastPing(measuresUpload: Bool = true) throws -> SpeedTest.State {
        var candidates = try IdentifiedArray(uniqueElements: order)
        for candidate in candidates where candidate.server.host == prague {
            candidates[id: candidate.id]?.ping = .pending
        }
        var state = SpeedTest.State()
        state.candidates = candidates
        state.phase = .pinging
        state.$measuresUpload.withLock { $0 = measuresUpload }
        return state
    }

    /// Sends Prague's ping: the run ranks the servers, chooses Prague's first range and starts on its first port.
    private static func lastPing(_ store: TestStoreOf<SpeedTest>) async throws {
        let order = try order
        try await store.send(lastPingAction) {
            $0.candidates = IdentifiedArray(uniqueElements: order)
            $0.order = order
            $0.selection = SpeedTest.Selection(
                server: order[0].server,
                port: 5201,
                ping: order[0].pingResult,
                reason: .lowestPing
            )
            $0.phase = .connecting(.download)
        }
    }

    static let now = Date(timeIntervalSince1970: 1_790_900_000)

    /// A fixed date for the entries, and a history that records what the run saves.
    private static func store(
        _ state: SpeedTest.State,
        _ meter: RunFakes.Meter,
        history: RunFakes.History = RunFakes.History(),
        pings: RunFakes.Pings = RunFakes.Pings(),
        dependencies: (inout DependencyValues) -> Void = { _ in }
    ) -> TestStoreOf<SpeedTest> {
        TestStore(initialState: state) {
            SpeedTest()
        } withDependencies: {
            $0.pingService = pings.client
            $0.transferMeter = meter.client
            $0.historyClient = history.client
            $0.date = .constant(now)
            $0.uuid = .incrementing
            dependencies(&$0)
        }
    }
}
