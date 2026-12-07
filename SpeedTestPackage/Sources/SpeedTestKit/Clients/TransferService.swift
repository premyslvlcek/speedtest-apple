//
//  TransferService.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 01.10.2026.
//

import Dependencies
import DependenciesMacros

/// A running transfer over parallel connections. It has no clock and does no sampling:
/// the transfer meter reads `totalBytes()` on its own tick. It connects in `firstByte()`, so the meter's stall timeout
/// covers the connect and the protocol's setup too.
public struct TransferHandle: Sendable {
    /// Connects, and returns at the first byte. Throws why the transfer couldn't start.
    public var firstByte: @Sendable () async throws -> Void
    /// The bytes counted so far. Non-blocking: the transfer meter reads it on every sample tick.
    public var totalBytes: @Sendable () -> Int64
    /// False once a connection was lost, or the transfer was cancelled.
    public var isAlive: @Sendable () -> Bool
    /// Ends a transfer that ran its course, telling the server where the protocol has a way to (iperf3's `testEnd`),
    /// and returns the server's view of each stream (empty if it has none). The meter calls it after the last sample
    /// and gives it at most the stall timeout; `cancel()` follows either way.
    public var finish: @Sendable () async -> [StreamStat]
    /// Ends the transfer now: Stop, a failure, or after `finish()`.
    public var cancel: @Sendable () -> Void

    public init(
        firstByte: @escaping @Sendable () async throws -> Void,
        totalBytes: @escaping @Sendable () -> Int64,
        isAlive: @escaping @Sendable () -> Bool,
        finish: @escaping @Sendable () async -> [StreamStat] = { [] },
        cancel: @escaping @Sendable () -> Void
    ) {
        self.firstByte = firstByte
        self.totalBytes = totalBytes
        self.isAlive = isAlive
        self.finish = finish
        self.cancel = cancel
    }
}

public extension TransferHandle {
    /// A handle that never starts: `firstByte` throws `error`.
    static func failing(_ error: any Error) -> TransferHandle {
        TransferHandle(
            firstByte: { throw error },
            totalBytes: { 0 },
            isAlive: { false },
            cancel: {}
        )
    }
}

/// Starts a download or an upload against one port of a server.
@DependencyClient
public struct TransferService: Sendable {
    public var start: @Sendable (
        _ host: String,
        _ port: UInt16,
        _ direction: TransferDirection,
        _ configuration: TransferConfiguration
    ) -> TransferHandle = { _, _, _, _ in .failing(CancellationError()) }
}

public extension DependencyValues {
    @DependencyEntry(liveValue: TransferService.iperf3)
    var transferService = TransferService()
}
