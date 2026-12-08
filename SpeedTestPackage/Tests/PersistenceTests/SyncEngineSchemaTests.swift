//
//  SyncEngineSchemaTests.swift
//  PersistenceTests
//
//  Created by Premysl Vlcek on 08.12.2026.
//

import Persistence
import Testing

/// The sync engine checks the schema when it's made: a table it can't sync (a `UNIQUE` column, say) fails here,
/// not on a user's device, where the app would quietly run without sync.
struct SyncEngineSchemaTests {
    @Test func theSyncEngineAcceptsTheSchema() throws {
        _ = try AppDatabase.syncEngine(for: AppDatabase.inMemory())
    }
}
