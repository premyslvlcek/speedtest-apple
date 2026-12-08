//
//  CloudSync.swift
//  Persistence
//
//  Created by Premysl Vlcek on 08.12.2026.
//

import Dependencies
import DependenciesMacros

/// Syncing the database with the user's iCloud: on or off. The app decides when (Pro and the user's switch); this only
/// does it.
@DependencyClient
public struct CloudSync: Sendable {
    /// Sends what changed here since the last sync and fetches what changed elsewhere, then keeps doing so.
    public var start: @Sendable () async throws -> Void
    /// Stops syncing. The data on this device stays; edits made while stopped aren't sent later.
    public var stop: @Sendable () async -> Void = {}
}

public extension DependencyValues {
    @DependencyEntry(liveValue: CloudSync.live)
    var cloudSync = CloudSync()
}

public extension CloudSync {
    /// For the scripted run and previews: nothing leaves the device.
    static let disabled = CloudSync(start: {}, stop: {})
}
