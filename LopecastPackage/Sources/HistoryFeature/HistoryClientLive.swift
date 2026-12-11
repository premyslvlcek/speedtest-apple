//
//  HistoryClientLive.swift
//  HistoryFeature
//
//  Created by Premysl Vlcek on 02.10.2026.
//

import ComposableArchitecture
import Persistence
import SQLiteData

public extension HistoryClient {
    /// Inserts the run into the database; the history list, ordered by date, shows it first.
    static var live: HistoryClient {
        HistoryClient(save: { entry in
            @Dependency(\.defaultDatabase) var database
            withErrorReporting {
                try database.write { db in
                    try HistoryEntry.insert { entry }.execute(db)
                }
            }
        })
    }
}
