//
//  HistoryImportTests.swift
//  PersistenceTests
//
//  Created by Premysl Vlcek on 02.12.2026.
//

import Foundation
import SQLiteData
import Testing

@testable import Persistence

/// The one-time import of the history file from before the database. Each test opens a fresh temporary database.
@Suite struct HistoryImportTests {
    /// An entry saved before iperf3, with a provider and a city, and one saved after, without an upload or address.
    static let file = Data("""
    [
      {"date": 817866712, "serverProvider": "Homelab", "serverCity": "127.0.0.1", "pingMilliseconds": 0.2,
       "downloadMbps": 122154.8, "uploadMbps": 104845},
      {"date": 812000000, "serverProvider": "jablonka.cz", "serverCity": "Prague", "pingMilliseconds": 6,
       "downloadMbps": 248, "uploadMbps": 92, "ipAddress": "203.0.113.7", "ipProvider": "Example Networks"}
    ]
    """.utf8)

    @Test func theEntriesAreImportedAndTheFileDeleted() async throws {
        let url = try Self.write(Self.file)

        let database = try AppDatabase.make(importingHistoryFrom: url)

        let entries = try await database.read { db in
            try HistoryEntry.order { $0.date.desc() }.fetchAll(db)
        }
        #expect(entries.map(\.serverName) == ["Homelab", "jablonka.cz"])
        #expect(entries.map(\.serverHost) == ["127.0.0.1", "Prague"])
        #expect(entries.map(\.date) == [Date(timeIntervalSinceReferenceDate: 817_866_712),
                                        Date(timeIntervalSinceReferenceDate: 812_000_000)])
        #expect(entries.map(\.uploadMbps) == [104_845, 92])
        #expect(entries.map(\.ipAddress) == [nil, "203.0.113.7"])
        #expect(Set(entries.map(\.id)).count == 2)
        #expect(!FileManager.default.fileExists(atPath: url.path(percentEncoded: false)))
    }

    /// A file it can't read doesn't stop the app: nothing is imported and the file stays.
    @Test func aFileThatDoesNotDecodeIsKept() async throws {
        let url = try Self.write(Data("not json".utf8))

        let database = try AppDatabase.make(importingHistoryFrom: url)

        let count = try await database.read { db in
            try HistoryEntry.count().fetchOne(db)
        }
        #expect(count == 0)
        #expect(FileManager.default.fileExists(atPath: url.path(percentEncoded: false)))
    }

    private static func write(_ data: Data) throws -> URL {
        let directory = URL.temporaryDirectory.appending(component: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(component: "history.json")
        try data.write(to: url)
        return url
    }
}
