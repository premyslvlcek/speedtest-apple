//
//  ServerChoice.swift
//  ServersFeature
//
//  Created by Premysl Vlcek on 02.12.2026.
//

import ComposableArchitecture
import Foundation

/// Which server the next run measures: the fastest hosted one, or a saved one the user picked.
public enum ServerChoice: Hashable, Sendable {
    /// The hosted servers, fastest by ping. Saved servers never join: a server on the LAN would always win, and
    /// Automatic would stop meaning "my internet".
    case automatic
    case saved(UUID)

    /// As remembered between launches: `nil` for Automatic, else the saved server's id.
    init(storedID: String?) {
        self = storedID.flatMap(UUID.init(uuidString:)).map(Self.saved) ?? .automatic
    }

    var storedID: String? {
        switch self {
        case .automatic:
            nil

        case let .saved(id):
            id.uuidString
        }
    }
}

public extension SharedKey where Self == AppStorageKey<String?> {
    /// The picked server, remembered between launches. A string: app storage keeps no UUIDs.
    static var chosenServerID: Self {
        appStorage("chosenServerID")
    }
}
