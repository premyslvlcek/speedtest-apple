//
//  LastRunTests.swift
//  LopecastFeatureTests
//
//  Created by Premysl Vlcek on 12.12.2026.
//

import Foundation
import Persistence
import Testing

@testable import LopecastFeature

/// The last run as Shortcuts reads it: the Pro values only with Pro, and what Siri says.
struct LastRunTests {
    static let entry = HistoryEntry(
        id: UUID(),
        recordedAt: Date(timeIntervalSince1970: 1_790_900_000),
        serverName: "Prague",
        serverHost: "iperf.example.invalid",
        pingMilliseconds: 6,
        downloadMbps: 412,
        uploadMbps: 88,
        ipAddress: nil,
        ipProvider: nil,
        downloadPingMilliseconds: 40,
        uploadPingMilliseconds: 95,
        udpMbps: 10,
        udpDownloadJitterMilliseconds: 0.4,
        udpDownloadLossPercent: 0.25,
        udpUploadJitterMilliseconds: 1.1,
        udpUploadLossPercent: 0.1
    )

    @Test func withProItHasTheHigherLoadedPingAndUDPValues() {
        let run = LastRun(Self.entry, isPro: true)

        #expect(run.loadedPingMilliseconds == 95)
        #expect(run.udpLossPercent == 0.25)
        #expect(run.udpJitterMilliseconds == 1.1)
    }

    @Test func withoutProItHasNone() {
        let run = LastRun(Self.entry, isPro: false)

        #expect(run.downloadMbps == 412)
        #expect(run.loadedPingMilliseconds == nil)
        #expect(run.udpLossPercent == nil)
        #expect(run.udpJitterMilliseconds == nil)
    }

    @Test(arguments: [
        (88.0, "Download 412 Mbps, upload 88.0 Mbps, ping 6\u{00A0}ms."),
        (nil, "Download 412 Mbps, ping 6\u{00A0}ms.")
    ])
    func theSummarySaysTheSpeedsAndPing(upload: Double?, expected: String) {
        var entry = Self.entry
        entry.uploadMbps = upload
        let summary = LastRun(entry, isPro: false).summary(locale: Locale(identifier: "en_US"))

        #expect(String(localized: summary) == expected)
    }
}
