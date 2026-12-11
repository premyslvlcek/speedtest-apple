//
//  SavedServer.swift
//  Persistence
//
//  Created by Premysl Vlcek on 02.12.2026.
//

import Foundation
import SQLiteData

/// An iperf3 server the user added: their own box at home, or one on a VPS. One port; the catalog's hosted servers
/// are the ones with a range.
@Table
public struct SavedServer: Hashable, Identifiable, Sendable {
    /// A UUID, not a row number, so iCloud sync can merge rows made on different devices.
    public let id: UUID
    /// What the list shows. The form fills in the host when the user leaves it empty.
    public var name: String
    public var host: String
    public var port: Int

    public init(id: UUID, name: String, host: String, port: Int) {
        self.id = id
        self.name = name
        self.host = host
        self.port = port
    }
}
