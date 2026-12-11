//
//  ClientRequest.swift
//  IPerf3
//
//  Created by Premysl Vlcek on 11.12.2026.
//

import Foundation

/// The test a client asks for, as the server reads it: the JSON frame after `parameterExchange`.
///
/// The server side of `TestParameters`. It reads only the keys that decide whether and how the test can run, and
/// ignores the rest (`window`, `pacing_timer`, `client_version`, the UDP and GSO settings), as iperf3's own server
/// ignores options it doesn't use. A missing key reads as iperf3's default, except `tcp`: a request that doesn't
/// say TCP isn't one.
public struct ClientRequest: Sendable, Equatable {
    /// Which side sends, from the client's point of view.
    public enum Direction: Sendable, Equatable {
        /// iperf3's default: the client sends, the server receives.
        case clientSends
        /// `-R`: the server sends.
        case serverSends
        /// `--bidir`: both send at once. The client's first `parallelStreams` data connections carry what it sends,
        /// the next `parallelStreams` what the server sends.
        case both
    }

    /// True for TCP (`"tcp": true`). False for UDP or SCTP, which this server doesn't run.
    public var isTCP: Bool
    public var direction: Direction
    /// The data connections per direction (`-P`).
    public var parallelStreams: Int
    /// The test length (`-t`), in seconds. 0 when the test is bounded by bytes or blocks instead.
    public var durationSeconds: Int
    /// The bytes to send (`-n`), 0 when the test runs for a time.
    public var byteLimit: Int64
    /// The blocks to send (`-k`), 0 when the test runs for a time.
    public var blockLimit: Int64
    /// The size of each write (`-l`).
    public var blockSize: Int
    /// The seconds left out of the results at the start (`-O`).
    public var omitSeconds: Int
    /// The rate the sender is held to (`-b`), in bits per second; 0 when unlimited.
    public var bitsPerSecond: Int64

    public init(
        isTCP: Bool = true,
        direction: Direction = .clientSends,
        parallelStreams: Int = 1,
        durationSeconds: Int = 10,
        byteLimit: Int64 = 0,
        blockLimit: Int64 = 0,
        blockSize: Int = TestParameters.defaultBlockSize,
        omitSeconds: Int = 0,
        bitsPerSecond: Int64 = 0
    ) {
        self.isTCP = isTCP
        self.direction = direction
        self.parallelStreams = parallelStreams
        self.durationSeconds = durationSeconds
        self.byteLimit = byteLimit
        self.blockLimit = blockLimit
        self.blockSize = blockSize
        self.omitSeconds = omitSeconds
        self.bitsPerSecond = bitsPerSecond
    }

    /// The data connections the client opens: `parallelStreams`, twice that for `--bidir`.
    public var dataConnectionCount: Int {
        direction == .both ? parallelStreams * 2 : parallelStreams
    }
}

extension ClientRequest: Decodable {
    private enum CodingKeys: String, CodingKey {
        case tcp
        case reverse
        case bidirectional
        case parallel
        case time
        case num
        case blockcount
        case len
        case omit
        case bandwidth
    }

    /// iperf3 writes its flags as `true`; `reverse` and `bidirectional` are left out when off.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = ClientRequest()
        isTCP = try container.decodeIfPresent(Bool.self, forKey: .tcp) ?? false
        if try container.decodeIfPresent(Bool.self, forKey: .bidirectional) == true {
            direction = .both
        } else if try container.decodeIfPresent(Bool.self, forKey: .reverse) == true {
            direction = .serverSends
        } else {
            direction = .clientSends
        }
        parallelStreams = try container.decodeIfPresent(Int.self, forKey: .parallel) ?? defaults.parallelStreams
        durationSeconds = try container.decodeIfPresent(Int.self, forKey: .time) ?? defaults.durationSeconds
        byteLimit = try container.decodeIfPresent(Int64.self, forKey: .num) ?? 0
        blockLimit = try container.decodeIfPresent(Int64.self, forKey: .blockcount) ?? 0
        blockSize = try container.decodeIfPresent(Int.self, forKey: .len) ?? defaults.blockSize
        omitSeconds = try container.decodeIfPresent(Int.self, forKey: .omit) ?? 0
        bitsPerSecond = try container.decodeIfPresent(Int64.self, forKey: .bandwidth) ?? 0
    }
}
