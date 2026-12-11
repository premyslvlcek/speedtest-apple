//
//  TestParameters.swift
//  IPerf3
//
//  Created by Premysl Vlcek on 28.11.2026.
//

import Foundation

/// The test the client asks for, sent as JSON after `parameterExchange`.
///
/// Only a TCP test of a set duration. The keys and the fixed values are the ones iperf 3.22.1 sends for
/// `iperf3 -c host -t <time> -P <parallel> [-R]`, so the server sees the same request as from its own client.
public struct TestParameters: Sendable, Equatable {
    /// Which way the data flows, from the device's side.
    public enum Direction: Sendable, Equatable {
        /// The device sends (iperf3's default).
        case upload
        /// The server sends: iperf3's reverse mode (`-R`).
        case download
    }

    /// iperf3's default TCP block size, 128 KiB: the size of each write on a data connection.
    public static let defaultBlockSize = 131_072

    public var direction: Direction
    /// The number of data connections (`-P`).
    public var parallelStreams: Int
    /// The test length the server is told (`-t`), in whole seconds. The client may end the test earlier with
    /// `testEnd`; the server only uses this to give up on a client that never does.
    public var durationSeconds: Int
    /// The size of each write (`-l`).
    public var blockSize: Int
    /// Sent as `client_version`. The server only logs it.
    public var clientVersion: String

    public init(
        direction: Direction,
        parallelStreams: Int,
        durationSeconds: Int,
        blockSize: Int = Self.defaultBlockSize,
        clientVersion: String
    ) {
        self.direction = direction
        self.parallelStreams = parallelStreams
        self.durationSeconds = durationSeconds
        self.blockSize = blockSize
        self.clientVersion = clientVersion
    }
}

extension TestParameters: Encodable {
    private enum CodingKeys: String, CodingKey {
        case tcp
        case omit
        case time
        case num
        case blockcount
        case parallel
        case reverse
        case len
        case pacingTimer = "pacing_timer"
        case clientVersion = "client_version"
    }

    /// The fixed values are iperf3's defaults: no omitted warm-up, no byte or block limit (the test runs for `time`),
    /// a 1000 µs pacing timer. `reverse` is only sent for a download, as iperf3 does.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(true, forKey: .tcp)
        try container.encode(0, forKey: .omit)
        try container.encode(durationSeconds, forKey: .time)
        try container.encode(0, forKey: .num)
        try container.encode(0, forKey: .blockcount)
        try container.encode(parallelStreams, forKey: .parallel)
        if direction == .download {
            try container.encode(true, forKey: .reverse)
        }
        try container.encode(blockSize, forKey: .len)
        try container.encode(1000, forKey: .pacingTimer)
        try container.encode(clientVersion, forKey: .clientVersion)
    }
}
