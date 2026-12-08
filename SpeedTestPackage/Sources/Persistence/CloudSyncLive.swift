//
//  CloudSyncLive.swift
//  Persistence
//
//  Created by Premysl Vlcek on 08.12.2026.
//

import Dependencies
import Foundation
import SQLiteData

public extension CloudSync {
    /// The registered `defaultSyncEngine`, resolved on each call, so it's the one the app prepared at launch.
    static var live: CloudSync {
        CloudSync(
            start: {
                @Dependency(\.defaultSyncEngine) var engine
                try await engine.start()
            },
            stop: {
                @Dependency(\.defaultSyncEngine) var engine
                engine.stop()
            }
        )
    }
}

public extension AppDatabase {
    /// The iCloud container, created under the team that publishes the app. Its name can never change.
    static let containerIdentifier = "iCloud.cz.silverden.lopecast"

    /// The engine that syncs saved servers, history and the test options through the user's private iCloud database. It doesn't
    /// start by itself: the app starts it once it knows the user has Pro and wants it.
    ///
    /// It checks the schema when it's made and throws for one it can't sync (a `UNIQUE` column, say). Every column
    /// added later has to be nullable, or `NOT NULL ON CONFLICT REPLACE DEFAULT …`, because a device on an older
    /// version sends records without it.
    static func syncEngine(for database: any DatabaseWriter) throws -> SyncEngine {
        try SyncEngine(
            for: database,
            tables: SavedServer.self,
            HistoryEntry.self,
            StoredTestOptions.self,
            containerIdentifier: containerIdentifier,
            startImmediately: false
        )
    }
}
