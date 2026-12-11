//
//  ServerChoice.swift
//  ServersFeature
//
//  Created by Premysl Vlcek on 02.12.2026.
//

import ComposableArchitecture
import Foundation

/// Which server the next run measures: the fastest hosted one, a saved one, or a nearby device the user picked.
public enum ServerChoice: Hashable, Sendable {
    /// The hosted servers, fastest by ping. Saved and nearby servers never join: a server on the LAN would always
    /// win, and Automatic would stop meaning "my internet".
    case automatic
    case saved(UUID)
    /// A nearby device, by its Bonjour name.
    case nearby(String)

    /// As remembered between launches: `nil` for Automatic, else the saved server's id.
    init(storedID: String?) {
        self = storedID.flatMap(UUID.init(uuidString:)).map(Self.saved) ?? .automatic
    }

    /// A nearby device isn't remembered: it's there while it serves, so the next launch starts on Automatic.
    var storedID: String? {
        switch self {
        case .automatic, .nearby:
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

public extension SharedKey where Self == AppStorageKey<Bool> {
    /// Whether the user has asked to find nearby devices: from then on the list looks for them whenever it's on
    /// screen. Until then it doesn't, so the local network prompt comes only from that tap.
    static var findsNearby: Self {
        appStorage("findsNearby")
    }
}
