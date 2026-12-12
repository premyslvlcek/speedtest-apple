//
//  SpeedTestUDPTests.swift
//  LopecastFeatureTests
//
//  Created by Premysl Vlcek on 12.12.2026.
//

import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import HistoryFeature
import LopecastKit
import Persistence
import ProFeature
import SQLiteData
import Testing
import TestSupport

@testable import LopecastFeature

/// The UDP test after the transfers (Pro): download, then upload when upload is measured, then the run is finished
/// and saved. A UDP failure never fails the run. How the meter measures and maps its failures is UDPMeter's (its
/// tests).
@MainActor
@Suite(.mainSerialExecutor, .dependency(\.defaultDatabase, AppDatabase.inMemory())) struct SpeedTestUDPTests {
    static let now = Date(timeIntervalSince1970: 1_790_900_000)

    static let firstHalf = UDPLossInterval(start: 0, end: 0.5, lost: 1, packets: 45)
    static let downloadResult = UDPResult(jitterMilliseconds: 0.4, lost: 1, packets: 400)
    static let uploadIntervals = [
        UDPLossInterval(start: 0, end: 1, lost: 0, packets: 90),
        UDPLossInterval(start: 1, end: 2, lost: 3, packets: 90)
    ]
    static let uploadResult = UDPResult(jitterMilliseconds: 1.1, lost: 3, packets: 450)

    /// After the TCP upload, each UDP direction on the chosen server's port at the options' rate; its intervals and
    /// result are kept, and the run is saved with them once the upload's has come.
    @Test func bothDirectionsRunAfterTheTransfersAndAreSaved() async throws {
        let meter = Meter([
            .download: .events([.interval(Self.firstHalf), .result(Self.downloadResult, intervals: [])]),
            .upload: .events([.result(Self.uploadResult, intervals: Self.uploadIntervals)])
        ])
        let history = RunFakes.History()
        let store = Self.store(Self.afterTheDownload(measuresUpload: true), meter, history: history)
        let selection = try #require(store.state.selection)

        await store.send(\.transferResponse, (.upload, .success(()))) {
            $0.upload = SpeedTest.State.uploadSeries.last.map { TransferResult(lastSample: $0, wasPartial: false) }
            $0.phase = .measuringUDP(.download)
        }
        await store.receive(\.udpMeasured) {
            $0.udpDownloadIntervals = [Self.firstHalf]
        }
        await store.receive(\.udpMeasured) {
            $0.udpDownload = .measured(Self.downloadResult)
        }
        await store.receive(\.udpResponse) {
            $0.phase = .measuringUDP(.upload)
        }
        await store.receive(\.udpMeasured) {
            $0.udpUpload = .measured(Self.uploadResult)
            $0.udpUploadIntervals = Self.uploadIntervals
        }
        await store.receive(\.udpResponse) {
            $0.phase = .finished
            $0.finishedAt = Self.now
        }

        #expect(meter.starts.value == [
            Meter.Start(host: selection.server.host, port: selection.port, direction: .download, mbps: 10),
            Meter.Start(host: selection.server.host, port: selection.port, direction: .upload, mbps: 10)
        ])
        let saved = try #require(await history.saved(store).first)
        #expect(saved.udpMbps == 10)
        #expect(saved.udpDownloadJitterMilliseconds == 0.4)
        #expect(saved.udpDownloadLossPercent == 0.25)
        #expect(saved.udpUploadJitterMilliseconds == 1.1)
        #expect(saved.udpUploadLossPercent == 3.0 / 450 * 100)
    }

    /// A server that doesn't answer UDP downloading won't uploading: the upload isn't tried, and the run is saved
    /// with its TCP results and no UDP values.
    @Test func aBlockedDownloadSkipsTheUpload() async throws {
        let meter = Meter([.download: .failure(UDPFailure.blocked)])
        let history = RunFakes.History()
        let store = Self.store(Self.afterTheDownload(measuresUpload: true), meter, history: history)
        store.exhaustivity = .off

        await store.send(\.transferResponse, (.upload, .success(())))
        await store.receive(\.udpResponse) {
            $0.udpDownload = .failed(.blocked)
            $0.udpUpload = .failed(.blocked)
            $0.phase = .finished
        }

        #expect(meter.starts.value.map(\.direction) == [.download])
        let saved = try #require(await history.saved(store).first)
        #expect(saved.uploadMbps != nil)
        #expect(saved.udpMbps == 10)
        #expect(saved.udpDownloadLossPercent == nil)
        #expect(saved.udpUploadLossPercent == nil)
    }

    /// Any other failure ends that direction only: the upload still runs.
    @Test func aFailedDownloadStillRunsTheUpload() async {
        let meter = Meter([
            .download: .failure(UDPFailure.failed),
            .upload: .events([.result(Self.uploadResult, intervals: [])])
        ])
        let store = Self.store(Self.afterTheDownload(measuresUpload: true), meter)
        store.exhaustivity = .off

        await store.send(\.transferResponse, (.upload, .success(())))
        await store.receive(\.udpResponse) {
            $0.udpDownload = .failed(.failed)
            $0.phase = .measuringUDP(.upload)
        }
        await store.receive(\.udpResponse) {
            $0.udpUpload = .measured(Self.uploadResult)
            $0.phase = .finished
        }
    }

    /// Without the switch, or without Pro (it lapsed after the switch was turned on), the run ends with its
    /// transfers.
    @Test(arguments: [(isPro: true, measuresUDP: false), (isPro: false, measuresUDP: true)])
    func withoutTheSwitchOrProTheRunEndsWithItsTransfers(isPro: Bool, measuresUDP: Bool) async {
        let meter = Meter([:])
        var state = Self.afterTheDownload(measuresUpload: false)
        state.$isPro.withLock { $0 = isPro }
        state.$measuresUDP.withLock { $0 = measuresUDP }
        state.runsUDP = state.isPro && state.measuresUDP
        let store = Self.store(state, meter)
        store.exhaustivity = .off

        await store.send(\.transferResponse, (.download, .success(()))) {
            $0.phase = .finished
        }
        await store.finish()

        #expect(meter.starts.value.isEmpty)
    }

    /// Stop while UDP runs keeps the run: its transfers had ended. It finishes and is saved with the UDP measured
    /// so far, and nothing more is measured.
    @Test func stopDuringUDPKeepsTheRun() async throws {
        let meter = Meter([
            .download: .events([.result(Self.downloadResult, intervals: [])]),
            .upload: .waits
        ])
        let history = RunFakes.History()
        let store = Self.store(Self.afterTheDownload(measuresUpload: true), meter, history: history)
        store.exhaustivity = .off

        await store.send(\.transferResponse, (.upload, .success(())))
        await store.receive(\.udpResponse) {
            $0.phase = .measuringUDP(.upload)
        }
        await store.send(\.view.startStopTapped) {
            $0.phase = .finished
            $0.finishedAt = Self.now
        }
        await store.finish()

        #expect(meter.starts.value.map(\.direction) == [.download, .upload])
        #expect(store.state.udpUpload == nil)
        let saved = try #require(await history.saved(store).first)
        #expect(saved.uploadMbps != nil)
        #expect(saved.udpDownloadLossPercent == 0.25)
        #expect(saved.udpUploadLossPercent == nil)
    }

    /// The switch is Pro: without it, it opens the paywall and stays off.
    @Test func theSwitchWithoutProOpensThePaywall() async {
        let store = TestStore(initialState: SpeedTest.State()) {
            SpeedTest()
        }

        await store.send(\.view.udpToggled, true) {
            $0.paywall = Paywall.State(reason: .udp)
        }
        #expect(!store.state.measuresUDP)
    }

    @Test func theSwitchWithProIsRemembered() async {
        let state = SpeedTest.State()
        state.$isPro.withLock { $0 = true }
        let store = TestStore(initialState: state) {
            SpeedTest()
        }

        await store.send(\.view.udpToggled, true) {
            $0.$measuresUDP.withLock { $0 = true }
        }
    }

    /// The download has just ended on a Pro run with UDP at 10 Mbps; with `measuresUpload`, the upload has too.
    private static func afterTheDownload(measuresUpload: Bool) -> SpeedTest.State {
        var state = SpeedTest.State.downloadingFixture
        state.$isPro.withLock { $0 = true }
        state.$measuresUDP.withLock { $0 = true }
        state.$measuresUpload.withLock { $0 = measuresUpload }
        state.runsUDP = true
        state.runOptions.udpMbps = 10
        if measuresUpload {
            state.downloadSamples = SpeedTest.State.downloadSeries
            state.download = SpeedTest.State.downloadSeries.last.map {
                TransferResult(lastSample: $0, wasPartial: false)
            }
            state.uploadSamples = SpeedTest.State.uploadSeries
            state.phase = .uploading
        }
        return state
    }

    private static func store(
        _ state: SpeedTest.State,
        _ meter: Meter,
        history: RunFakes.History = RunFakes.History()
    ) -> TestStoreOf<SpeedTest> {
        TestStore(initialState: state) {
            SpeedTest()
        } withDependencies: {
            $0.udpMeter = meter.client
            $0.historyClient = history.client
            $0.date = .constant(now)
            $0.uuid = .incrementing
        }
    }

    /// Plays a script per direction and records what it was asked to measure.
    final class Meter: Sendable {
        struct Start: Equatable {
            var host: String
            var port: UInt16
            var direction: TransferDirection
            var mbps: Int
        }

        enum Script: Sendable {
            case events([UDPMeterEvent])
            case failure(UDPFailure)
            /// Until it's cancelled.
            case waits
        }

        let starts = LockIsolated<[Start]>([])
        private let scripts: [TransferDirection: Script]

        init(_ scripts: [TransferDirection: Script]) {
            self.scripts = scripts
        }

        var client: UDPMeter {
            UDPMeter { host, port, direction, mbps in
                self.starts.withValue { $0.append(Start(host: host, port: port, direction: direction, mbps: mbps)) }
                return AsyncThrowingStream { continuation in
                    switch self.scripts[direction] {
                    case let .events(events)?:
                        events.forEach { continuation.yield($0) }
                        continuation.finish()

                    case let .failure(failure)?:
                        continuation.finish(throwing: failure)

                    case .waits?:
                        break

                    case nil:
                        Issue.record("UDP \(direction) wasn't expected")
                        continuation.finish()
                    }
                }
            }
        }
    }
}
