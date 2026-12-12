//
//  StoredTestOptions.swift
//  Persistence
//
//  Created by Premysl Vlcek on 08.12.2026.
//

import Foundation
import LopecastKit
import SQLiteData

/// The Pro user's test options: one row, the same on every device, so iCloud sync carries them (and Reset) to the
/// user's other devices. There's no row until the user first changes them; until then the standard options apply.
@Table("testOptions")
public struct StoredTestOptions: Equatable, Identifiable, Sendable {
    /// The one row's id, fixed, so every device edits the same record and sync merges them, the last edit of each
    /// field winning: 6C0F6A5E-2B7C-4C55-9D3A-0D8E5B7F1A01, written as bytes so there's no optional to unwrap.
    public static let rowID = UUID(uuid: (
        0x6C, 0x0F, 0x6A, 0x5E, 0x2B, 0x7C, 0x4C, 0x55,
        0x9D, 0x3A, 0x0D, 0x8E, 0x5B, 0x7F, 0x1A, 0x01
    ))

    public var id: UUID
    public var streams: Int
    public var downloadSeconds: Int
    public var uploadSeconds: Int
    /// `nil` in a row written before the UDP test existed: the standard rate.
    public var udpMbps: Int?

    public init(_ options: TestOptions) {
        id = Self.rowID
        streams = options.streams
        downloadSeconds = options.downloadSeconds
        uploadSeconds = options.uploadSeconds
        udpMbps = options.udpMbps
    }

    /// Within the ranges, whatever another device or an older version wrote.
    public var options: TestOptions {
        TestOptions(
            streams: streams,
            downloadSeconds: downloadSeconds,
            uploadSeconds: uploadSeconds,
            udpMbps: udpMbps ?? TestOptions.standardUDPMbps
        )
        .clamped
    }
}

public extension StoredTestOptions {
    /// The one row, if the user has changed the options anywhere.
    static var row: Where<StoredTestOptions> {
        Self.where { $0.id.eq(rowID) }
    }
}
