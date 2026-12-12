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

    /// The protocol of the data connections.
    public enum Transport: Sendable, Equatable {
        case tcp
        /// UDP (`-u`), sent at a fixed target rate (`-b`).
        case udp(bitsPerSecond: Int)
    }

    /// iperf3's default TCP block size, 128 KiB: the size of each write on a data connection.
    public static let defaultBlockSize = 131_072
    /// The UDP datagram size (`-l`). iperf3 derives its own from the control connection's TCP segment size, which an
    /// app can't read; 1400 bytes fit in one packet on Ethernet with IPv6, PPPoE and most VPNs, so none is
    /// fragmented.
    public static let defaultDatagramSize = 1400
    /// iperf3's default UDP rate, 1 Mbit/s (`-b 1M`, in binary megabits as iperf3 counts them).
    public static let defaultUDPBitsPerSecond = 1_048_576

    public var transport: Transport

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
    /// Asks the server for its own report (`--get-server-output`), which comes with its results as text: the only
    /// place a UDP upload's loss per interval can be read, since the server is the receiver.
    public var asksForServerOutput: Bool

    public init(
        transport: Transport = .tcp,
        direction: Direction,
        parallelStreams: Int,
        durationSeconds: Int,
        blockSize: Int = Self.defaultBlockSize,
        clientVersion: String,
        asksForServerOutput: Bool = false
    ) {
        self.transport = transport
        self.direction = direction
        self.parallelStreams = parallelStreams
        self.durationSeconds = durationSeconds
        self.blockSize = blockSize
        self.clientVersion = clientVersion
        self.asksForServerOutput = asksForServerOutput
    }
}

extension TestParameters: Encodable {
    private enum CodingKeys: String, CodingKey {
        case tcp
        case udp
        case omit
        case time
        case num
        case blockcount
        case parallel
        case reverse
        case len
        case bandwidth
        case pacingTimer = "pacing_timer"
        case gso
        case gsoDatagramSize = "gso_dg_size"
        case gsoBufferSize = "gso_bf_size"
        case gro
        case groBufferSize = "gro_bf_size"
        case getServerOutput = "get_server_output"
        case clientVersion = "client_version"
    }

    /// The largest UDP payload, which iperf3 sends as its GSO and GRO buffer sizes with both turned off.
    private static let maxUDPPayload = 65507

    /// The fixed values are iperf3's defaults: no omitted warm-up, no byte or block limit (the test runs for `time`),
    /// a 1000 µs pacing timer. `reverse` is only sent for a download, as iperf3 does. UDP adds the rate and iperf3's
    /// segmentation offload settings, off.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch transport {
        case .tcp:
            try container.encode(true, forKey: .tcp)

        case let .udp(bitsPerSecond):
            try container.encode(true, forKey: .udp)
            try container.encode(bitsPerSecond, forKey: .bandwidth)
            try container.encode(0, forKey: .gso)
            try container.encode(0, forKey: .gsoDatagramSize)
            try container.encode(Self.maxUDPPayload, forKey: .gsoBufferSize)
            try container.encode(0, forKey: .gro)
            try container.encode(Self.maxUDPPayload, forKey: .groBufferSize)
        }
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
        if asksForServerOutput {
            try container.encode(1, forKey: .getServerOutput)
        }
        try container.encode(clientVersion, forKey: .clientVersion)
    }
}
