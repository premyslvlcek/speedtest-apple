//
//  ServerLimits.swift
//  IPerf3
//
//  Created by Premysl Vlcek on 11.12.2026.
//

import Foundation

/// What this server runs, and the iperf3 error it answers anything else with.
///
/// The server checks the request right after reading it, and refuses it with `serverError` before any data
/// connection opens, as iperf3's own server does for a test longer than `--server-max-duration`. The client then
/// prints iperf3's own message for the number.
public struct ServerLimits: Sendable, Equatable {
    /// The longest test, in seconds: the same cap as the demo server.
    public var maximumDurationSeconds: Int
    /// The most data connections per direction: iperf3's own `MAX_STREAMS`, which its client also enforces.
    public var maximumParallelStreams: Int
    /// The largest write: iperf3's `MAX_BLOCKSIZE`, 1 MiB.
    public var maximumBlockSize: Int

    public init(maximumDurationSeconds: Int = 80, maximumParallelStreams: Int = 128, maximumBlockSize: Int = 1 << 20) {
        self.maximumDurationSeconds = maximumDurationSeconds
        self.maximumParallelStreams = maximumParallelStreams
        self.maximumBlockSize = maximumBlockSize
    }

    /// The `i_errno` to refuse `request` with, nil when the server runs it.
    ///
    /// - Not TCP (`-u`), bounded by bytes or blocks (`-n`, `-k`), with omitted seconds (`-O`), or a rate limit on
    ///   what the server sends (`-b` with `-R` or `--bidir`): `IEUNIMP`, not implemented. A rate limit on what the
    ///   client sends is the client's own business.
    /// - Longer than the maximum, or with no time at all: `IEMAXSERVERTESTDURATIONEXCEEDED`.
    /// - Fewer than one or more than the maximum data connections: `IENUMSTREAMS`.
    /// - An empty write, or one over the maximum: `IEBLOCKSIZE`.
    public func refusal(of request: ClientRequest) -> Int32? {
        let serverSends = request.direction != .clientSends
        let boundedOtherwise = request.byteLimit > 0 || request.blockLimit > 0 || request.omitSeconds > 0
        let pacedByServer = serverSends && request.bitsPerSecond > 0
        if !request.isTCP || boundedOtherwise || pacedByServer {
            return ErrorNumber.notImplemented
        }
        if request.durationSeconds < 1 || request.durationSeconds > maximumDurationSeconds {
            return ErrorNumber.durationExceeded
        }
        if request.parallelStreams < 1 || request.parallelStreams > maximumParallelStreams {
            return ErrorNumber.tooManyStreams
        }
        if request.blockSize < 1 || request.blockSize > maximumBlockSize {
            return ErrorNumber.blockSize
        }

        return nil
    }
}

/// The `i_errno` values this server sends (`iperf_api.h` in esnet/iperf 3.22).
public enum ErrorNumber {
    /// `IENUMSTREAMS`: "number of parallel streams too large".
    public static let tooManyStreams: Int32 = 6
    /// `IEBLOCKSIZE`: "block size too large".
    public static let blockSize: Int32 = 7
    /// `IEUNIMP`: "an option you are trying to set is not implemented yet".
    public static let notImplemented: Int32 = 13
    /// `IEMAXSERVERTESTDURATIONEXCEEDED`: "client's requested duration exceeds the server's maximum permitted limit".
    public static let durationExceeded: Int32 = 37
}
