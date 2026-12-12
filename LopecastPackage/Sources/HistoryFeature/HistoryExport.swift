//
//  HistoryExport.swift
//  HistoryFeature
//
//  Created by Premysl Vlcek on 08.12.2026.
//

import CoreTransferable
import Foundation
import LopecastKit
import Persistence
import UniformTypeIdentifiers

/// Every stored result of one kind (runs, or served tests) as a file for a spreadsheet or a script, written only
/// when the share sheet asks for it. Each kind has its own columns, so no row has half of them empty.
/// Machine-readable in every locale: UTC ISO 8601 dates, dots for decimals, English column names.
public struct HistoryExport: Transferable, Sendable {
    public enum Format: Sendable {
        /// One row per run, RFC 4180: a header, CRLF line ends, fields quoted when they need it.
        case csv
        /// Every run with its streams, which a flat CSV row can't hold.
        case json
    }

    let entries: [HistoryEntry]
    let kind: History.Kind
    let format: Format
    /// The day in the file's name, in the user's time zone.
    let exportedAt: Date

    /// `entries` are all of `kind`, as `History.State.shownEntries` gives them.
    public init(_ entries: [HistoryEntry], kind: History.Kind, format: Format, exportedAt: Date) {
        self.entries = entries
        self.kind = kind
        self.format = format
        self.exportedAt = exportedAt
    }

    public static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { export in
            Data(export.csv().utf8)
        }
        .exportingCondition { $0.format == .csv }
        .suggestedFileName { $0.fileName() }
        DataRepresentation(exportedContentType: .json) { export in
            try export.json()
        }
        .exportingCondition { $0.format == .json }
        .suggestedFileName { $0.fileName() }
    }

    func fileName(in timeZone: TimeZone = .current) -> String {
        let day = exportedAt.formatted(Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day())
        let name = kind == .tests ? "Lopecast History" : "Lopecast Served Tests"
        return "\(name) \(day).\(format == .csv ? "csv" : "json")"
    }
}

extension HistoryExport {
    static let csvHeader = [
        "date", "server_name", "server_host", "ping_ms", "download_mbps", "upload_mbps", "ip_address", "ip_provider",
        "jitter_ms", "download_ping_ms", "upload_ping_ms",
        "udp_mbps", "udp_download_jitter_ms", "udp_download_loss_percent", "udp_upload_jitter_ms",
        "udp_upload_loss_percent"
    ]

    static let servedCSVHeader = ["date", "client", "received_mbps", "sent_mbps", "udp_jitter_ms", "udp_loss_percent"]

    func csv() -> String {
        let rows = switch kind {
        case .tests:
            [Self.csvHeader] + entries.map(Self.runFields)

        case .served:
            [Self.servedCSVHeader] + entries.map(Self.servedFields)
        }
        return rows
            .map { $0.map(Self.field).joined(separator: ",") + "\r\n" }
            .joined()
    }

    func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return switch kind {
        case .tests:
            try encoder.encode(ExportedHistory(runs: entries.map(ExportedRun.init)))

        case .served:
            try encoder.encode(ExportedServedTests(servedTests: entries.map(ExportedServedTest.init)))
        }
    }

    private static func runFields(_ entry: HistoryEntry) -> [String] {
        [
            timestamp(entry.date),
            entry.serverName,
            entry.serverHost,
            entry.pingMilliseconds.map { number($0, decimals: 1) } ?? "",
            number(entry.downloadMbps, decimals: 2),
            entry.uploadMbps.map { number($0, decimals: 2) } ?? "",
            entry.ipAddress ?? "",
            entry.ipProvider ?? "",
            entry.jitterMilliseconds.map { number($0, decimals: 1) } ?? "",
            entry.downloadPingMilliseconds.map { number($0, decimals: 1) } ?? "",
            entry.uploadPingMilliseconds.map { number($0, decimals: 1) } ?? "",
            entry.udpMbps.map(String.init) ?? "",
            entry.udpDownloadJitterMilliseconds.map { number($0, decimals: 2) } ?? "",
            entry.udpDownloadLossPercent.map { number($0, decimals: 2) } ?? "",
            entry.udpUploadJitterMilliseconds.map { number($0, decimals: 2) } ?? "",
            entry.udpUploadLossPercent.map { number($0, decimals: 2) } ?? ""
        ]
    }

    private static func servedFields(_ entry: HistoryEntry) -> [String] {
        [
            timestamp(entry.date),
            entry.serverHost,
            entry.receivedMbps.map { number($0, decimals: 2) } ?? "",
            entry.sentMbps.map { number($0, decimals: 2) } ?? "",
            entry.udpJitterMilliseconds.map { number($0, decimals: 2) } ?? "",
            entry.udpLossPercent.map { number($0, decimals: 2) } ?? ""
        ]
    }

    /// A field as RFC 4180 writes it: in quotes, with its quotes doubled, when it holds a comma, a quote or a line
    /// break; as it is otherwise.
    static func field(_ value: String) -> String {
        guard value.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) else {
            return value
        }

        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func timestamp(_ date: Date) -> String {
        date.formatted(.iso8601)
    }

    private static func number(_ value: Double, decimals: Int) -> String {
        value.formatted(
            .number.precision(.fractionLength(decimals)).grouping(.never).locale(Locale(identifier: "en_US_POSIX"))
        )
    }
}

/// The JSON file: a version, so a later format can change without breaking a reader, and the runs, newest first.
private struct ExportedHistory: Encodable {
    var version = 1
    var runs: [ExportedRun]
}

private struct ExportedRun: Encodable {
    var id: UUID
    var date: Date
    var serverName: String
    var serverHost: String
    var pingMilliseconds: Double?
    var downloadMbps: Double
    var uploadMbps: Double?
    var ipAddress: String?
    var ipProvider: String?
    var downloadStreams: [StreamStat]
    var uploadStreams: [StreamStat]
    /// Added later in version 1: a reader that doesn't know them skips them; runs from before have none.
    var jitterMilliseconds: Double?
    var downloadPingMilliseconds: Double?
    var uploadPingMilliseconds: Double?
    var udpMbps: Int?
    var udpDownloadJitterMilliseconds: Double?
    var udpDownloadLossPercent: Double?
    var udpUploadJitterMilliseconds: Double?
    var udpUploadLossPercent: Double?

    init(_ entry: HistoryEntry) {
        id = entry.id
        date = entry.date
        serverName = entry.serverName
        serverHost = entry.serverHost
        pingMilliseconds = entry.pingMilliseconds
        downloadMbps = entry.downloadMbps
        uploadMbps = entry.uploadMbps
        ipAddress = entry.ipAddress
        ipProvider = entry.ipProvider
        downloadStreams = entry.downloadStreams
        uploadStreams = entry.uploadStreams
        jitterMilliseconds = entry.jitterMilliseconds
        downloadPingMilliseconds = entry.downloadPingMilliseconds
        uploadPingMilliseconds = entry.uploadPingMilliseconds
        udpMbps = entry.udpMbps
        udpDownloadJitterMilliseconds = entry.udpDownloadJitterMilliseconds
        udpDownloadLossPercent = entry.udpDownloadLossPercent
        udpUploadJitterMilliseconds = entry.udpUploadJitterMilliseconds
        udpUploadLossPercent = entry.udpUploadLossPercent
    }
}

/// The served tests' JSON file: versioned like the runs', under its own key, so a reader can't take one for the
/// other.
private struct ExportedServedTests: Encodable {
    var version = 1
    var servedTests: [ExportedServedTest]
}

private struct ExportedServedTest: Encodable {
    var id: UUID
    var date: Date
    /// The client's address.
    var client: String
    var receivedMbps: Double?
    var sentMbps: Double?
    /// Added later in version 1: a UDP test's, as the receiving side counted them.
    var udpJitterMilliseconds: Double?
    var udpLossPercent: Double?

    init(_ entry: HistoryEntry) {
        id = entry.id
        date = entry.date
        client = entry.serverHost
        receivedMbps = entry.receivedMbps
        sentMbps = entry.sentMbps
        udpJitterMilliseconds = entry.udpJitterMilliseconds
        udpLossPercent = entry.udpLossPercent
    }
}
