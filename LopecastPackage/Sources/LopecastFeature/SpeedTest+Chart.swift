//
//  SpeedTest+Chart.swift
//  LopecastFeature
//
//  Created by Premysl Vlcek on 02.10.2026.
//

import DesignSystem
import ICMP
import LopecastKit

extension SpeedTest.State {
    struct ChartSeries: Equatable, Sendable {
        var points: [ChartPoint]
        var average: Double?
        var duration: Double
        var direction: TransferDirection
    }

    /// The running phase's live samples; once the run ends, the download with its average, or the upload with its own
    /// when the user switches to it.
    var chartSeries: ChartSeries? {
        switch phase {
        case .connecting(.download), .downloading:
            return ChartSeries(
                points: Self.points(downloadSamples),
                average: nil,
                duration: runOptions.downloadDuration.inSeconds,
                direction: .download
            )

        case .connecting(.upload), .uploading:
            return ChartSeries(
                points: Self.points(uploadSamples),
                average: nil,
                duration: runOptions.uploadDuration.inSeconds,
                direction: .upload
            )

        case .finished, .interrupted:
            guard !downloadSamples.isEmpty else {
                return nil
            }

            if chartKind == .upload, chartKinds.contains(.upload) {
                return ChartSeries(
                    points: Self.points(uploadSamples),
                    average: upload?.averageMbps,
                    duration: runOptions.uploadDuration.inSeconds,
                    direction: .upload
                )
            }

            return ChartSeries(
                points: Self.points(downloadSamples),
                average: download?.averageMbps,
                duration: runOptions.downloadDuration.inSeconds,
                direction: .download
            )

        case .failed, .fetchingServers, .idle, .measuringUDP, .pinging:
            return nil
        }
    }

    /// What an ended run's graph can switch between: the download, the upload when it was measured, and the ping when
    /// any came back under load. Empty while a run goes on, and with nothing to switch to.
    var chartKinds: [SpeedTest.ChartKind] {
        switch phase {
        case .finished, .interrupted:
            guard !downloadSamples.isEmpty else {
                return []
            }

            var kinds: [SpeedTest.ChartKind] = [.download]
            if !uploadSamples.isEmpty {
                kinds.append(.upload)
            }
            if (downloadPings + uploadPings).contains(where: { $0.rtt != nil }) {
                kinds.append(.ping)
            }
            if !(udpDownloadIntervals + udpUploadIntervals).isEmpty {
                kinds.append(.udp)
            }
            return kinds.count > 1 ? kinds : []

        case .connecting, .downloading, .failed, .fetchingServers, .idle, .measuringUDP, .pinging, .uploading:
            return []
        }
    }

    struct UDPSeries: Equatable, Sendable {
        var download: [LossBar]
        var upload: [LossBar]
        var duration: Double
    }

    /// The UDP loss graph: live while UDP is measured, and once the run ends when it's the one chosen. The upload's
    /// bars follow the download's on one axis.
    var udpSeries: UDPSeries? {
        let isShown = switch phase {
        case .measuringUDP:
            true

        case .finished, .interrupted:
            chartKind == .udp && isPro && chartKinds.contains(.udp)

        case .connecting, .downloading, .failed, .fetchingServers, .idle, .pinging, .uploading:
            false
        }
        guard isShown else {
            return nil
        }

        let span = SpeedTest.configuration.udpDuration.inSeconds
        return UDPSeries(
            download: udpDownloadIntervals.map { Self.bar($0, offset: 0) },
            upload: udpUploadIntervals.map { Self.bar($0, offset: span) },
            duration: measuresUpload ? 2 * span : span
        )
    }

    private static func bar(_ interval: UDPLossInterval, offset: Double) -> LossBar {
        LossBar(start: offset + interval.start, end: offset + interval.end, percent: interval.lossPercent)
    }

    struct PingSeries: Equatable, Sendable {
        var download: [PingPoint]
        var upload: [PingPoint]
        var idle: Double?
        var duration: Double
    }

    /// The ping graph, when it's the one chosen (Pro): each transfer's replies from its first sample, the upload's
    /// after the download's.
    var pingSeries: PingSeries? {
        guard chartKind == .ping, isPro, chartKinds.contains(.ping) else {
            return nil
        }

        let downloadSpan = runOptions.downloadDuration.inSeconds
        return PingSeries(
            download: Self.points(downloadPings, from: downloadSamples, offset: 0),
            upload: Self.points(uploadPings, from: uploadSamples, offset: downloadSpan),
            idle: selection?.ping?.median?.inMilliseconds,
            duration: downloadSpan + (uploadSamples.isEmpty ? 0 : runOptions.uploadDuration.inSeconds)
        )
    }

    /// The pings started with the transfer's first sample, so their times count from it. Lost ones aren't drawn.
    private static func points(
        _ pings: [PingReply],
        from samples: [ThroughputSample],
        offset: Double
    ) -> [PingPoint] {
        let start = samples.first?.elapsed ?? .zero
        return pings.compactMap { ping in
            ping.rtt.map {
                PingPoint(seconds: offset + (start + ping.sentAt).inSeconds, milliseconds: $0.inMilliseconds)
            }
        }
    }

    private static func points(_ samples: [ThroughputSample]) -> [ChartPoint] {
        samples.map { ChartPoint(seconds: $0.elapsed.inSeconds, mbps: $0.currentMbps) }
    }
}
