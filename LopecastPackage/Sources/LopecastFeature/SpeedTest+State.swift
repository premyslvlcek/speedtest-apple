//
//  SpeedTest+State.swift
//  LopecastFeature
//
//  Created by Premysl Vlcek on 01.10.2026.
//

import ComposableArchitecture
import Foundation
import HistoryFeature
import ICMP
import LopecastKit
import Persistence

extension SpeedTest.State {
    /// From Start until the run finishes, fails or is interrupted.
    public var isRunning: Bool {
        switch phase {
        case .connecting, .downloading, .fetchingServers, .measuringUDP, .pinging, .uploading:
            true

        case .failed, .finished, .idle, .interrupted:
            false
        }
    }

    /// What the next Start measures with: the stored options with Pro, the standard ones without.
    var nextRunOptions: TestOptions {
        isPro ? storedOptions?.options ?? .standard : .standard
    }

    /// A clean screen for a new run. The servers stay: they're the user's, not the run's; and so does Serve, whose
    /// listener keeps running.
    mutating func reset() {
        let (servers, mode, serve) = (servers, mode, serve)
        self = Self()
        self.servers = servers
        self.mode = mode
        self.serve = serve
    }

    /// The Test / Serve switch waits while a run or a client's test goes on.
    var isModeLocked: Bool {
        isRunning || serve.test != nil
    }

    mutating func select(_ candidate: Candidate, port: UInt16, reason: SelectionReason) {
        selection = SpeedTest.Selection(
            server: candidate.server,
            port: port,
            ping: candidate.pingResult,
            reason: reason
        )
    }

    /// The first sample of a transfer is its first byte: the phase moves from connecting to measuring.
    mutating func record(_ sample: ThroughputSample, _ direction: TransferDirection) {
        switch direction {
        case .download:
            downloadSamples.append(sample)
            phase = .downloading

        case .upload:
            uploadSamples.append(sample)
            phase = .uploading
        }
    }

    /// Counts a ping while its transfer runs. One that comes back after the transfer has ended isn't counted: `false`.
    mutating func recordLoadedPing(_ sample: PingReply, _ direction: TransferDirection) -> Bool {
        switch (direction, phase) {
        case (.download, .downloading):
            downloadPings.append(sample)
            return true

        case (.upload, .uploading):
            uploadPings.append(sample)
            return true

        default:
            return false
        }
    }

    mutating func finishUpload() {
        if let last = uploadSamples.last {
            upload = TransferResult(lastSample: last, wasPartial: false)
        }
        phase = .finished
    }

    /// An upload that can't start doesn't spoil the run: it finishes with the download alone. An interruption keeps
    /// the partial upload.
    mutating func uploadFailed(_ error: any Error) {
        guard let error = SpeedTestError.mapping(error) else {
            return
        }
        guard !error.isInterruption else {
            end(with: error)
            return
        }

        isUploadUnavailable = true
        phase = .finished
    }

    /// A UDP download's intervals come one by one; an upload's come with its result, from the server's report.
    mutating func record(_ event: UDPMeterEvent, _ direction: TransferDirection) {
        switch (event, direction) {
        case let (.interval(interval), .download):
            udpDownloadIntervals.append(interval)

        case (.interval, .upload):
            break

        case let (.result(result, _), .download):
            udpDownload = .measured(result)

        case let (.result(result, intervals), .upload):
            udpUpload = .measured(result)
            udpUploadIntervals = intervals
        }
    }

    mutating func setUDP(_ outcome: SpeedTest.UDPOutcome, _ direction: TransferDirection) {
        switch direction {
        case .download:
            udpDownload = outcome

        case .upload:
            udpUpload = outcome
        }
    }

    /// An interruption keeps a partial result; anything else is a failure.
    mutating func end(with error: SpeedTestError) {
        switch error {
        case .connectionLost:
            interrupt(.connectionLost)

        case .networkChanged:
            interrupt(.networkChanged)

        case .noServers, .offline, .serverBusy, .transferFailed:
            phase = .failed(error)
        }
    }

    /// Ends the run early. The partial result is the last sample of whichever transfer was running; nothing is
    /// invented when no sample exists yet.
    mutating func interrupt(_ reason: SpeedTest.Interruption) {
        if download == nil, let last = downloadSamples.last {
            download = TransferResult(lastSample: last, wasPartial: true)
        } else if download != nil, upload == nil, let last = uploadSamples.last {
            upload = TransferResult(lastSample: last, wasPartial: true)
        }

        phase = .interrupted(reason)
    }
}

extension SpeedTest.State {
    /// What the history keeps of this run: the server, the ping and its jitter, both averages, the ping under load and
    /// the address.
    func historyEntry(id: UUID, date: Date) -> HistoryEntry? {
        guard let server = selection?.server, let download else {
            return nil
        }
        return HistoryEntry(
            id: id,
            recordedAt: date,
            serverName: server.name,
            serverHost: server.host,
            pingMilliseconds: selection?.ping?.median?.inMilliseconds,
            downloadMbps: download.averageMbps,
            uploadMbps: upload?.averageMbps,
            ipAddress: clientIP?.address,
            ipProvider: clientIP?.provider,
            downloadStreams: downloadStreams,
            uploadStreams: upload == nil ? [] : uploadStreams,
            jitterMilliseconds: jitterMilliseconds,
            downloadPingMilliseconds: loadedPing.download,
            uploadPingMilliseconds: upload == nil ? nil : loadedPing.upload,
            udpMbps: runsUDP ? runOptions.udpMbps : nil,
            udpDownloadJitterMilliseconds: udpDownload?.result?.jitterMilliseconds,
            udpDownloadLossPercent: udpDownload?.result?.lossPercent,
            udpUploadJitterMilliseconds: udpUpload?.result?.jitterMilliseconds,
            udpUploadLossPercent: udpUpload?.result?.lossPercent
        )
    }
}

extension SpeedTest.UDPOutcome {
    /// What was measured; `nil` when the direction failed.
    var result: UDPResult? {
        guard case let .measured(result) = self else {
            return nil
        }

        return result
    }
}
