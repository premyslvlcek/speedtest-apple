//
//  AppDatabase.swift
//  Persistence
//
//  Created by Premysl Vlcek on 02.12.2026.
//

import Foundation
import SQLiteData

/// The app's SQLite database and its schema. Tables are created by migrations in plain SQL, which never change once
/// shipped: a later change is a new migration.
public enum AppDatabase {
    /// The database on disk in Application Support when live; a fresh temporary one in tests and previews.
    public static func make() throws -> any DatabaseWriter {
        let database = try defaultDatabase()
        try migrator.migrate(database)
        return database
    }

    /// A database in memory: for the scripted run, tests, and the app when the file can't be opened (saved servers
    /// then last until the app quits).
    public static func inMemory() -> any DatabaseWriter {
        do {
            let database = try DatabaseQueue()
            try migrator.migrate(database)
            return database
        } catch {
            preconditionFailure("Migrating an empty in-memory database can't fail: \(error)")
        }
    }

    static var migrator: DatabaseMigrator {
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
        return migrator
    }
}
