//
//  SpeedTestChartSeriesTests.swift
//  LopecastFeatureTests
//
//  Created by Premysl Vlcek on 02.10.2026.
//

import ComposableArchitecture
import DependenciesTestSupport
import DesignSystem
import ICMP
import LopecastKit
import Persistence
import ProFeature
import SQLiteData
import Testing
import TestSupport

@testable import LopecastFeature

/// Which samples the chart draws: the running transfer's, then the download with its average.
@MainActor
@Suite(.mainSerialExecutor, .dependency(\.defaultDatabase, AppDatabase.inMemory())) struct SpeedTestChartSeriesTests {
    @Test func noChartBeforeATransfer() {
        #expect(SpeedTest.State.pingingFixture.chartSeries == nil)
    }

    @Test func downloadingDrawsTheLiveDownload() throws {
        let state = SpeedTest.State.downloadingFixture
        let series = try #require(state.chartSeries)
        let last = try #require(state.downloadSamples.last)

        #expect(series.direction == .download)
        #expect(series.average == nil)
        #expect(series.duration == 15)
        #expect(series.points.count == state.downloadSamples.count)
        #expect(series.points.last == ChartPoint(seconds: last.elapsed.inSeconds, mbps: last.currentMbps))
    }

    @Test func uploadingDrawsTheLiveUpload() throws {
        var state = SpeedTest.State.finishedFixture
        state.upload = nil
        state.uploadSamples = Array(SpeedTest.State.uploadSeries.prefix(8))
        state.phase = .uploading
        let series = try #require(state.chartSeries)

        #expect(series.direction == .upload)
        #expect(series.duration == 10)
        #expect(series.points.count == 8)
        #expect(series.average == nil)
    }

    @Test func finishedDrawsTheDownloadWithItsAverage() throws {
        let state = SpeedTest.State.finishedFixture
        let series = try #require(state.chartSeries)

        #expect(series.direction == .download)
        #expect(series.points.count == state.downloadSamples.count)
        #expect(series.average == state.download?.averageMbps)
    }

    @Test func stoppedBeforeAnySampleHasNoChart() {
        var state = SpeedTest.State.pingingFixture
        state.interrupt(.stopped)

        #expect(state.chartSeries == nil)
    }

    // MARK: - The switch on an ended run

    static var finishedWithPings: SpeedTest.State {
        var state = SpeedTest.State.finishedFixture
        state.downloadPings = [
            PingReply(sentAt: .zero, rtt: .milliseconds(30)),
            PingReply(sentAt: .seconds(1), rtt: nil)
        ]
        state.uploadPings = [PingReply(sentAt: .milliseconds(500), rtt: .milliseconds(80))]
        return state
    }

    @Test func anEndedRunSwitchesBetweenWhatItMeasured() {
        var downloadOnly = SpeedTest.State.finishedFixture
        downloadOnly.uploadSamples = []
        downloadOnly.upload = nil

        #expect(Self.finishedWithPings.chartKinds == [.download, .upload, .ping])
        #expect(SpeedTest.State.finishedFixture.chartKinds == [.download, .upload])
        // Nothing to switch to.
        #expect(downloadOnly.chartKinds.isEmpty)
        #expect(SpeedTest.State.downloadingFixture.chartKinds.isEmpty)
    }

    @Test func theUploadGraphHasItsOwnAverage() throws {
        var state = SpeedTest.State.finishedFixture
        state.chartKind = .upload
        let series = try #require(state.chartSeries)

        #expect(series.direction == .upload)
        #expect(series.average == state.upload?.averageMbps)
    }

    /// The upload's pings follow the download's on one axis, each from its transfer's first sample; lost ones aren't
    /// drawn.
    @Test func thePingGraphPutsTheUploadAfterTheDownload() throws {
        var state = Self.finishedWithPings
        state.$isPro.withLock { $0 = true }
        state.chartKind = .ping
        let series = try #require(state.pingSeries)
        let downloadStart = try #require(state.downloadSamples.first).elapsed.inSeconds
        let uploadStart = try #require(state.uploadSamples.first).elapsed.inSeconds

        #expect(series.download == [PingPoint(seconds: downloadStart, milliseconds: 30)])
        #expect(series.upload == [PingPoint(seconds: 15 + uploadStart + 0.5, milliseconds: 80)])
        #expect(series.duration == 25)
    }

    @Test(arguments: [false, true])
    func thePingGraphIsPro(isPro: Bool) async {
        let state = Self.finishedWithPings
        state.$isPro.withLock { $0 = isPro }
        let store = TestStore(initialState: state) {
            SpeedTest()
        }

        await store.send(\.view.chartKindChanged, .ping) {
            if isPro {
                $0.chartKind = .ping
            } else {
                $0.paywall = Paywall.State(reason: .pingGraph)
            }
        }
    }
}
