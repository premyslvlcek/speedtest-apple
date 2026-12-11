//
//  LegacyHistory.swift
//  Persistence
//
//  Created by Premysl Vlcek on 02.12.2026.
//

import Foundation

/// The history as it was kept before the database: a JSON array in `history.json`, newest first. Read once, by the
/// migration that imports it.
enum LegacyHistory {
    /// One entry of the file. The keys are older still: a server was a provider and a city before iperf3; the
    /// provider is the name and the city the host line. Dates are seconds since 2001, `JSONEncoder`'s default.
    struct Entry: Decodable {
        let date: Date
        let serverProvider: String
        let serverCity: String
        let pingMilliseconds: Double?
        let downloadMbps: Double
        let uploadMbps: Double?
        let ipAddress: String?
        let ipProvider: String?
    }

    /// The file's entries as rows, each with a new id. Throws if the file can't be read or decoded.
    static func entries(at url: URL, id: () -> UUID) throws -> [HistoryEntry] {
        let entries = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: url))
        return entries.map { entry in
            HistoryEntry(
                id: id(),
                recordedAt: entry.date,
                serverName: entry.serverProvider,
                serverHost: entry.serverCity,
                pingMilliseconds: entry.pingMilliseconds,
                downloadMbps: entry.downloadMbps,
                uploadMbps: entry.uploadMbps,
                ipAddress: entry.ipAddress,
                ipProvider: entry.ipProvider
            )
        }
    }
}
