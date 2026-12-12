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
    /// The fastest this server sends UDP, all data connections together, in bits per second.
    public var maximumUDPBitsPerSecond: Int64

    /// A UDP datagram's bounds: its header, and the most macOS and iOS send or receive by default
    /// (`net.inet.udp.maxdgram`): larger ones fail to send, or arrive cut short. iperf3 asks for more only over
    /// loopback; its default follows the interface's MTU, 1460 bytes on Ethernet and Wi-Fi.
    static let udpDatagramSizes = UDPDatagramHeader.length ... 9216

    public init(
        maximumDurationSeconds: Int = 80,
        maximumParallelStreams: Int = 128,
        maximumBlockSize: Int = 1 << 20,
        maximumUDPBitsPerSecond: Int64 = 1_000_000_000
    ) {
        self.maximumDurationSeconds = maximumDurationSeconds
        self.maximumParallelStreams = maximumParallelStreams
        self.maximumBlockSize = maximumBlockSize
        self.maximumUDPBitsPerSecond = maximumUDPBitsPerSecond
    }

    /// The `i_errno` to refuse `request` with, nil when the server runs it.
    ///
    /// - Neither TCP nor UDP (SCTP), bounded by bytes or blocks (`-n`, `-k`), or with omitted seconds (`-O`):
    ///   `IEUNIMP`, not implemented. So is TCP with a rate limit on what the server sends (`-b` with `-R` or
    ///   `--bidir`); a rate limit on what the client sends is the client's own business. UDP runs either way but not
    ///   both (`--bidir`), and only with 32-bit datagram numbers.
    /// - UDP the server would send faster than its maximum, or unlimited: `IETOTALRATE`.
    /// - A UDP datagram smaller than its header or larger than this device sends: `IEUDPBLOCKSIZE`.
    /// - Longer than the maximum, or with no time at all: `IEMAXSERVERTESTDURATIONEXCEEDED`.
    /// - Fewer than one or more than the maximum data connections: `IENUMSTREAMS`.
    /// - An empty TCP write, or one over the maximum: `IEBLOCKSIZE`.
    public func refusal(of request: ClientRequest) -> Int32? {
        let isUDP = request.isUDP && !request.isTCP
        let boundedOtherwise = request.byteLimit > 0 || request.blockLimit > 0 || request.omitSeconds > 0
        if !request.isTCP && !isUDP || boundedOtherwise {
            return ErrorNumber.notImplemented
        }
        if isUDP, let code = udpRefusal(of: request) {
            return code
        }
        if !isUDP, request.direction != .clientSends, request.bitsPerSecond > 0 {
            return ErrorNumber.notImplemented
        }
        if request.durationSeconds < 1 || request.durationSeconds > maximumDurationSeconds {
            return ErrorNumber.durationExceeded
        }
        if request.parallelStreams < 1 || request.parallelStreams > maximumParallelStreams {
            return ErrorNumber.tooManyStreams
        }
        if !isUDP, request.blockSize < 1 || request.blockSize > maximumBlockSize {
            return ErrorNumber.blockSize
        }

        return nil
    }

    private func udpRefusal(of request: ClientRequest) -> Int32? {
        if request.direction == .both || request.hasUDP64BitCounters {
            return ErrorNumber.notImplemented
        }
        if request.direction == .serverSends {
            let total = request.bitsPerSecond.multipliedReportingOverflow(by: Int64(max(request.parallelStreams, 1)))
            if request.bitsPerSecond < 1 || total.overflow || total.partialValue > maximumUDPBitsPerSecond {
                return ErrorNumber.totalRate
            }
        }
        if !Self.udpDatagramSizes.contains(request.blockSize) {
            return ErrorNumber.udpBlockSize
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
    /// `IEUDPBLOCKSIZE`: "block size invalid".
    public static let udpBlockSize: Int32 = 20
    /// `IETOTALRATE`: "total required bandwidth is larger than server limit".
    public static let totalRate: Int32 = 27
    /// `IEMAXSERVERTESTDURATIONEXCEEDED`: "client's requested duration exceeds the server's maximum permitted limit".
    public static let durationExceeded: Int32 = 37
}
