//
//  HistoryExport.swift
//  HistoryFeature
//
//  Created by Premysl Vlcek on 08.12.2026.
//

import CoreTransferable
import Foundation
import Persistence
import SpeedTestKit
import UniformTypeIdentifiers

/// Every stored run as a file for a spreadsheet or a script, written only when the share sheet asks for it.
/// Machine-readable in every locale: UTC ISO 8601 dates, dots for decimals, English column names.
public struct HistoryExport: Transferable, Sendable {
    public enum Format: Sendable {
        /// One row per run, RFC 4180: a header, CRLF line ends, fields quoted when they need it.
        case csv
        /// Every run with its streams, which a flat CSV row can't hold.
        case json
    }

    let entries: [HistoryEntry]
    let format: Format
    /// The day in the file's name, in the user's time zone.
    let exportedAt: Date

    public init(_ entries: [HistoryEntry], format: Format, exportedAt: Date) {
        self.entries = entries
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
        return "Lopecast History \(day).\(format == .csv ? "csv" : "json")"
    }
}

extension HistoryExport {
    static let csvHeader = [
        "date", "server_name", "server_host", "ping_ms", "download_mbps", "upload_mbps", "ip_address", "ip_provider"
    ]

    func csv() -> String {
        let rows = entries.map { entry in
            [
                Self.timestamp(entry.date),
                entry.serverName,
                entry.serverHost,
                entry.pingMilliseconds.map { Self.number($0, decimals: 1) } ?? "",
                Self.number(entry.downloadMbps, decimals: 2),
                entry.uploadMbps.map { Self.number($0, decimals: 2) } ?? "",
                entry.ipAddress ?? "",
                entry.ipProvider ?? ""
            ]
        }
        return ([Self.csvHeader] + rows)
            .map { $0.map(Self.field).joined(separator: ",") + "\r\n" }
            .joined()
    }

    func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(ExportedHistory(runs: entries.map(ExportedRun.init)))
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
    }
}
