//
//  PingService.swift
//  LopecastKit
//
//  Created by Premysl Vlcek on 01.10.2026.
//

import Dependencies
import DependenciesMacros
import ICMP

/// Sends ICMP echo requests to one host and reports the round-trip times.
@DependencyClient
public struct PingService: Sendable {
    public var ping: @Sendable (_ host: String, _ configuration: PingConfiguration) async -> PingResult
        = { _, configuration in .noReply(sent: configuration.count) }
    /// Pings the host once per `interval` until the stream is dropped, each ping waiting up to `timeout`: the latency
    /// while a transfer loads the line.
    public var loadedPings: @Sendable (_ host: String, _ interval: Duration, _ timeout: Duration)
        -> AsyncStream<PingReply> = { _, _, _ in AsyncStream { $0.finish() } }
}

public extension DependencyValues {
    @DependencyEntry(liveValue: PingService.live, previewValue: PingService.scripted)
    var pingService = PingService()
}
