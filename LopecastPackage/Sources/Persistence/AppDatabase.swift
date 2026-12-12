//
//  AppDatabase.swift
//  Persistence
//
//  Created by Premysl Vlcek on 02.12.2026.
//

import ConcurrencyExtras
import Foundation
import OSLog
import SQLiteData

/// The app's SQLite database and its schema. Tables are created by migrations in plain SQL, which never change once
/// shipped: a later change is a new migration.
public enum AppDatabase {
    /// The database on disk in Application Support when live; a fresh temporary one in tests and previews.
    ///
    /// - Parameter legacyHistory: the history file from before the database. Its entries are imported once, by a
    ///   migration, and the file is deleted once they're in. A file that can't be read is left where it is.
    public static func make(importingHistoryFrom legacyHistory: URL? = nil) throws -> any DatabaseWriter {
        let database = try defaultDatabase()
        let hasImported = LockIsolated(false)
        try migrator(importingHistoryFrom: legacyHistory, hasImported: hasImported).migrate(database)
        if hasImported.value, let legacyHistory {
            // After the commit: a crash in between leaves a file nothing reads again, never a lost history.
            try? FileManager.default.removeItem(at: legacyHistory)
        }
        return database
    }

    /// A database in memory: for the scripted run, tests, and the app when the file can't be opened (saved servers
    /// and history then last until the app quits).
    public static func inMemory() -> any DatabaseWriter {
        do {
            let database = try DatabaseQueue()
            try migrator(importingHistoryFrom: nil, hasImported: LockIsolated(false)).migrate(database)
            return database
        } catch {
            preconditionFailure("Migrating an empty in-memory database can't fail: \(error)")
        }
    }

    static func migrator(importingHistoryFrom legacyHistory: URL?, hasImported: LockIsolated<Bool>) -> DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("Create savedServers") { db in
            try #sql(
                """
                CREATE TABLE "savedServers" (
                  "id" TEXT PRIMARY KEY NOT NULL,
                  "name" TEXT NOT NULL,
                  "host" TEXT NOT NULL,
                  "port" INTEGER NOT NULL
                ) STRICT
                """
            )
            .execute(db)
        }
        migrator.registerMigration("Create historyEntries") { db in
            try #sql(
                """
                CREATE TABLE "historyEntries" (
                  "id" TEXT PRIMARY KEY NOT NULL,
                  "date" TEXT NOT NULL,
                  "serverName" TEXT NOT NULL,
                  "serverHost" TEXT NOT NULL,
                  "pingMilliseconds" REAL,
                  "downloadMbps" REAL NOT NULL,
                  "uploadMbps" REAL,
                  "ipAddress" TEXT,
                  "ipProvider" TEXT
                ) STRICT
                """
            )
            .execute(db)
            try #sql(
                """
                CREATE INDEX "historyEntries_date" ON "historyEntries"("date")
                """
            )
            .execute(db)
        }
        // Before the import, which writes whole rows: GRDB runs every unapplied migration in this order, so an
        // install that has already imported only gets these two columns.
        migrator.registerMigration("Add stream details to historyEntries") { db in
            // JSON arrays of `StreamStat`; runs from before have none.
            try #sql(
                """
                ALTER TABLE "historyEntries" ADD COLUMN "downloadStreams" TEXT NOT NULL DEFAULT '[]'
                """
            )
            .execute(db)
            try #sql(
                """
                ALTER TABLE "historyEntries" ADD COLUMN "uploadStreams" TEXT NOT NULL DEFAULT '[]'
                """
            )
            .execute(db)
        }
        // Also before the import, for the same reason. A served test (Pro) is a row with one or both of these set;
        // a run has neither. Nullable, as a synced table's added columns must be.
        migrator.registerMigration("Add served speeds to historyEntries") { db in
            try #sql(
                """
                ALTER TABLE "historyEntries" ADD COLUMN "receivedMbps" REAL
                """
            )
            .execute(db)
            try #sql(
                """
                ALTER TABLE "historyEntries" ADD COLUMN "sentMbps" REAL
                """
            )
            .execute(db)
        }
        // A run's jitter and its ping while each transfer ran (latency under load); `NULL` for runs from before, for
        // a server that didn't answer ICMP, and for served tests. Nullable, as a synced table's added columns must be.
        migrator.registerMigration("Add latency under load to historyEntries", migrate: addLatencyUnderLoad)
        migrator.registerMigration("Add UDP to historyEntries", migrate: addUDP)
        // A served UDP test's jitter and loss, its one direction's; `NULL` for runs and TCP tests. Nullable, as a
        // synced table's added columns must be. Before the import, which writes every column; a database that has
        // already imported gets it after, to the same effect.
        migrator.registerMigration("Add served UDP to historyEntries") { db in
            try db.execute(sql: #"ALTER TABLE "historyEntries" ADD COLUMN "udpJitterMilliseconds" REAL"#)
            try db.execute(sql: #"ALTER TABLE "historyEntries" ADD COLUMN "udpLossPercent" REAL"#)
        }
        migrator.registerMigration("Import history.json") { db in
            guard let legacyHistory,
                  FileManager.default.fileExists(atPath: legacyHistory.path(percentEncoded: false))
            else {
                return
            }

            let entries: [HistoryEntry]
            do {
                entries = try LegacyHistory.entries(at: legacyHistory, id: UUID.init)
            } catch {
                // The run goes on without the old history; the file stays for a later version to try.
                logger.error("Importing the history file failed: \(error.localizedDescription, privacy: .public)")
                return
            }

            for entry in entries {
                try HistoryEntry.insert { entry }.execute(db)
            }
            hasImported.setValue(true)
        }
        migrator.registerMigration("Create testOptions", migrate: createTestOptions)
        migrator.registerMigration("Add udpMbps to testOptions") { db in
            try db.execute(sql: #"ALTER TABLE "testOptions" ADD COLUMN "udpMbps" INTEGER"#)
        }
        return migrator
    }

    /// Its own function only to keep `migrator` short; registered in its place in the order above.
    private static func createTestOptions(_ db: Database) throws {
        // One row (`StoredTestOptions.rowID`), synced like the rest.
        try #sql(
            """
            CREATE TABLE "testOptions" (
              "id" TEXT PRIMARY KEY NOT NULL,
              "streams" INTEGER NOT NULL,
              "downloadSeconds" INTEGER NOT NULL,
              "uploadSeconds" INTEGER NOT NULL
            ) STRICT
            """
        )
        .execute(db)
    }

    /// Its own function only to keep `migrator` short; registered in its place in the order above.
    private static func addLatencyUnderLoad(_ db: Database) throws {
        try #sql(
            """
            ALTER TABLE "historyEntries" ADD COLUMN "jitterMilliseconds" REAL
            """
        )
        .execute(db)
        try #sql(
            """
            ALTER TABLE "historyEntries" ADD COLUMN "downloadPingMilliseconds" REAL
            """
        )
        .execute(db)
        try #sql(
            """
            ALTER TABLE "historyEntries" ADD COLUMN "uploadPingMilliseconds" REAL
            """
        )
        .execute(db)
    }

    /// Its own function only to keep `migrator` short; registered in its place in the order above.
    private static func addUDP(_ db: Database) throws {
        for (column, type) in [
            ("udpMbps", "INTEGER"),
            ("udpDownloadJitterMilliseconds", "REAL"),
            ("udpDownloadLossPercent", "REAL"),
            ("udpUploadJitterMilliseconds", "REAL"),
            ("udpUploadLossPercent", "REAL")
        ] {
            try db.execute(sql: "ALTER TABLE \"historyEntries\" ADD COLUMN \"\(column)\" \(type)")
        }
    }

    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "SpeedTest", category: "Database")
}
