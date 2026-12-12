//
//  LastRun.swift
//  LopecastFeature
//
//  Created by Premysl Vlcek on 12.12.2026.
//

import DesignSystem
import Foundation
import Persistence

/// The newest finished run, as Shortcuts and Siri read it ("Get Last Result"). Free, with the Pro values (the ping
/// under load, UDP) only with Pro, as the app shows them.
public struct LastRun: Equatable, Sendable {
    public var date: Date
    public var serverName: String
    public var downloadMbps: Double
    /// `nil` when upload wasn't measured.
    public var uploadMbps: Double?
    /// `nil` when the server didn't answer ICMP.
    public var pingMilliseconds: Double?
    /// Pro: the higher of the two pings under load, as History shows it.
    public var loadedPingMilliseconds: Double?
    /// Pro: the UDP test's higher loss and higher jitter of its directions, as History shows them.
    public var udpLossPercent: Double?
    public var udpJitterMilliseconds: Double?

    init(_ entry: HistoryEntry, isPro: Bool) {
        date = entry.date
        serverName = entry.serverName
        downloadMbps = entry.downloadMbps
        uploadMbps = entry.uploadMbps
        pingMilliseconds = entry.pingMilliseconds
        guard isPro else {
            return
        }

        loadedPingMilliseconds = [entry.downloadPingMilliseconds, entry.uploadPingMilliseconds].compactMap(\.self).max()
        udpLossPercent = [entry.udpDownloadLossPercent, entry.udpUploadLossPercent].compactMap(\.self).max()
        udpJitterMilliseconds = [entry.udpDownloadJitterMilliseconds, entry.udpUploadJitterMilliseconds]
            .compactMap(\.self).max()
    }

    /// What Siri says and Shortcuts shows: "Download 412 Mbps, upload 88 Mbps, ping 6 ms."
    public func summary(locale: Locale = .current) -> LocalizedStringResource {
        let download = SpeedFormat.mbps(downloadMbps, locale: locale)
        let ping = SpeedFormat.ping(milliseconds: pingMilliseconds, locale: locale)
        var summary: LocalizedStringResource = if let uploadMbps {
            .shortcutsSummary(download, SpeedFormat.mbps(uploadMbps, locale: locale), ping)
        } else {
            .shortcutsSummaryWithoutUpload(download, ping)
        }
        summary.locale = locale
        return summary
    }
}
