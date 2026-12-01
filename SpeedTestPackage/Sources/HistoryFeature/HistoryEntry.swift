//
//  HistoryEntry.swift
//  HistoryFeature
//
//  Created by Premysl Vlcek on 02.10.2026.
//

import ComposableArchitecture
import Foundation

/// One finished run, as the history list shows it. The values are copied, not referenced: the server list
/// changes, a past result doesn't.
public struct HistoryEntry: Codable, Hashable, Identifiable, Sendable {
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
        recordedAt date: Date,
        serverName: String,
        serverHost: String,
        pingMilliseconds: Double?,
        downloadMbps: Double,
        uploadMbps: Double?,
        ipAddress: String?,
        ipProvider: String?
    ) {
        self.date = date
        self.serverName = serverName
        self.serverHost = serverHost
        self.pingMilliseconds = pingMilliseconds
        self.downloadMbps = downloadMbps
        self.uploadMbps = uploadMbps
        self.ipAddress = ipAddress
        self.ipProvider = ipProvider
    }

    /// The file keeps the keys from before iperf3, when a server was a provider and a city, so older entries still
    /// read: the provider becomes the name and the city the host line.
    private enum CodingKeys: String, CodingKey {
        case date
        case serverName = "serverProvider"
        case serverHost = "serverCity"
        case pingMilliseconds
        case downloadMbps
        case uploadMbps
        case ipAddress
        case ipProvider
    }

    /// Two runs never finish at the same instant.
    public var id: Date {
        date
    }
}

public extension SharedKey where Self == FileStorageKey<[HistoryEntry]>.Default {
    /// The finished runs, newest first, in a JSON file in Application Support. Tests and previews keep it in
    /// memory (`defaultFileStorage`).
    static var history: Self {
        Self[.fileStorage(.applicationSupportDirectory.appending(component: "history.json")), default: []]
    }
}
