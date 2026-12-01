//
//  HistoryEntryTests.swift
//  HistoryFeatureTests
//
//  Created by Premysl Vlcek on 01.12.2026.
//

import Foundation
import HistoryFeature
import Testing

@Suite struct HistoryEntryTests {
    /// The history file outlives the change from Ubiquiti's directory to iperf3 servers: an entry saved with a
    /// provider and a city still reads, as the name and the host line.
    @Test func anEntrySavedBeforeIPerf3StillReads() throws {
        let saved = Data("""
        {"date": 0, "serverProvider": "jablonka.cz", "serverCity": "Prague", "pingMilliseconds": 6,
         "downloadMbps": 248, "uploadMbps": 92, "ipAddress": "203.0.113.7", "ipProvider": "Example Networks"}
        """.utf8)

        let entry = try JSONDecoder().decode(HistoryEntry.self, from: saved)

        #expect(entry.serverName == "jablonka.cz")
        #expect(entry.serverHost == "Prague")
    }
}
