//
//  ServerCatalog.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 01.12.2026.
//

import Dependencies
import DependenciesMacros

/// The servers a run can choose from.
@DependencyClient
public struct ServerCatalog: Sendable {
    /// The hosted servers: the list on our website when it can be read, else the one built into the app. Never
    /// fails, so a run always has servers to try.
    public var servers: @Sendable () async -> [Server] = { [] }
}

public extension DependencyValues {
    @DependencyEntry(
        liveValue: ServerCatalog.live(timeout: SpeedTestConfiguration.standard.catalogTimeout),
        previewValue: ServerCatalog.scripted
    )
    var serverCatalog = ServerCatalog()
}
