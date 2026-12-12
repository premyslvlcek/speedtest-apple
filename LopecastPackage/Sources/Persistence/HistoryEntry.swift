//
//  HistoryEntry.swift
//  Persistence
//
//  Created by Premysl Vlcek on 02.10.2026.
//

import Foundation
import LopecastKit
import SQLiteData

/// One finished run, or one test this device served (Pro), as the history list shows it. The values are copied, not
/// referenced: the server list changes, a past result doesn't.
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
    /// The server's view of each download stream; empty for runs from before it was recorded, or when the server
    /// didn't answer the ending in time.
    @Column(as: [StreamStat].JSONRepresentation.self)
    public var downloadStreams: [StreamStat] = []
    /// The same for upload, with no retransmits (the app can't read its own).
    @Column(as: [StreamStat].JSONRepresentation.self)
    public var uploadStreams: [StreamStat] = []
    /// A served test's average speed from the client, `nil` for a run and when the client didn't send.
    public var receivedMbps: Double?
    /// A served test's average speed to the client, `nil` for a run and when this device didn't send.
    public var sentMbps: Double?
    /// The idle ping's jitter; `nil` with fewer than two replies.
    public var jitterMilliseconds: Double?
    /// The median ping while the download ran; `nil` without a reply, or when the server didn't answer ICMP.
    public var downloadPingMilliseconds: Double?
    /// The same while the upload ran; `nil` also when upload wasn't measured.
    public var uploadPingMilliseconds: Double?
    /// The UDP test's rate; `nil` when UDP wasn't measured. The four below are `nil` for a direction that wasn't
    /// measured or measured nothing (UDP blocked).
    public var udpMbps: Int?
    public var udpDownloadJitterMilliseconds: Double?
    public var udpDownloadLossPercent: Double?
    public var udpUploadJitterMilliseconds: Double?
    public var udpUploadLossPercent: Double?
    /// A served UDP test's jitter and loss, as the receiving side counted them; `nil` for a run, a TCP test, and a
    /// UDP test no datagram reached.
    public var udpJitterMilliseconds: Double?
    public var udpLossPercent: Double?

    public init(
        id: UUID,
        recordedAt date: Date,
        serverName: String,
        serverHost: String,
        pingMilliseconds: Double?,
        downloadMbps: Double,
        uploadMbps: Double?,
        ipAddress: String?,
        ipProvider: String?,
        downloadStreams: [StreamStat] = [],
        uploadStreams: [StreamStat] = [],
        receivedMbps: Double? = nil,
        sentMbps: Double? = nil,
        jitterMilliseconds: Double? = nil,
        downloadPingMilliseconds: Double? = nil,
        uploadPingMilliseconds: Double? = nil,
        udpMbps: Int? = nil,
        udpDownloadJitterMilliseconds: Double? = nil,
        udpDownloadLossPercent: Double? = nil,
        udpUploadJitterMilliseconds: Double? = nil,
        udpUploadLossPercent: Double? = nil,
        udpJitterMilliseconds: Double? = nil,
        udpLossPercent: Double? = nil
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
        self.downloadStreams = downloadStreams
        self.uploadStreams = uploadStreams
        self.receivedMbps = receivedMbps
        self.sentMbps = sentMbps
        self.jitterMilliseconds = jitterMilliseconds
        self.downloadPingMilliseconds = downloadPingMilliseconds
        self.uploadPingMilliseconds = uploadPingMilliseconds
        self.udpMbps = udpMbps
        self.udpDownloadJitterMilliseconds = udpDownloadJitterMilliseconds
        self.udpDownloadLossPercent = udpDownloadLossPercent
        self.udpUploadJitterMilliseconds = udpUploadJitterMilliseconds
        self.udpUploadLossPercent = udpUploadLossPercent
        self.udpJitterMilliseconds = udpJitterMilliseconds
        self.udpLossPercent = udpLossPercent
    }
}

public extension HistoryEntry {
    /// A test this device served, with the client's address as the host. The run columns that must hold a value
    /// hold none that means anything: an empty name and a download of 0, which no list shows for a served test.
    init(id: UUID, recordedAt date: Date, served result: ServedTestResult) {
        // A UDP test no datagram reached measured no jitter and no loss.
        let udp = result.udp.flatMap { $0.packets > 0 ? $0 : nil }
        self.init(
            id: id,
            recordedAt: date,
            serverName: "",
            serverHost: result.info.peer,
            pingMilliseconds: nil,
            downloadMbps: 0,
            uploadMbps: nil,
            ipAddress: nil,
            ipProvider: nil,
            receivedMbps: result.receivedMbps,
            sentMbps: result.sentMbps,
            udpJitterMilliseconds: udp?.jitterMilliseconds,
            udpLossPercent: udp?.lossPercent
        )
    }

    /// A test this device served, not a run of its own.
    var isServed: Bool {
        receivedMbps != nil || sentMbps != nil
    }
}
