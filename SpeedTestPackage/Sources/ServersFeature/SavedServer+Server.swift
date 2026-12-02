//
//  SavedServer+Server.swift
//  ServersFeature
//
//  Created by Premysl Vlcek on 02.12.2026.
//

import Persistence
import SpeedTestKit

public extension Server {
    /// The server a run measures when the user picked this saved one. `nil` for a port the form wouldn't have let
    /// through (a row written by a later version, say).
    init?(saved: SavedServer) {
        guard let port = UInt16(exactly: saved.port), port > 0 else {
            return nil
        }

        self.init(name: saved.name, host: saved.host, ports: port ... port, source: .saved)
    }
}
