//
//  HistoryEntry.swift
//  Persistence
//
//  Created by Premysl Vlcek on 02.10.2026.
//

import Foundation
import SQLiteData

/// One finished run, as the history list shows it. The values are copied, not referenced: the server list
/// changes, a past result doesn't.
@Table("historyEntries")
public struct HistoryEntry: Hashable, Identifiable, Sendable {
    /// A UUID, not a row number, so iCloud sync can merge rows made on different devices.
    public let id: UUID
    public var date: Date
    public var serverName: String
    public var serverHost: String
    /// The chosen server's median ping; `nil` when it didn't answer ICMP.
    public var pingMilliseconds: Double?
    public var downloadMbps: Double
    /// `nil` when upload wasn't measured, or couldn't start.
    public var uploadMbps: Double?
    public var ipAddress: String?
    public var ipProvider: String?

    public init(
        id: UUID,
        recordedAt date: Date,
        serverName: String,
        serverHost: String,
        pingMilliseconds: Double?,
        downloadMbps: Double,
        uploadMbps: Double?,
        ipAddress: String?,
        ipProvider: String?
    ) {
        self.id = id
        self.date = date
        self.serverName = serverName
        self.serverHost = serverHost
        self.pingMilliseconds = pingMilliseconds
        self.downloadMbps = downloadMbps
        self.uploadMbps = uploadMbps
        self.ipAddress = ipAddress
        self.ipProvider = ipProvider
    }
}
