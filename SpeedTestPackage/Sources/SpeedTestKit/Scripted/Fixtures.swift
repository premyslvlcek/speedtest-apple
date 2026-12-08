//
//  Fixtures.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 01.10.2026.
//

import Foundation
import ICMP

/// Sample data for previews, the scripted clients and tests. The hosts are fake (`.example.invalid`); the ping
/// pattern mirrors real servers: one never answers ICMP, and one host serves two port ranges.
public enum Fixtures {
    public static let prague = Coordinate(latitude: 50.0755, longitude: 14.4378)

    /// An address from the documentation range (RFC 5737), never a real device's.
    public static let clientIP = ClientIP(address: "203.0.113.7", provider: "Example Networks")

    /// In the catalog's order, which is not by latency.
    public static let servers: [Server] = [
        frankfurt,
        amsterdam,
        homelab,
        pragueLow,
        pragueHigh,
        vienna
    ]

    /// The servers a run pings, ping pending.
    public static let candidates = ServerSelector.candidates(
        from: servers,
        maximum: SpeedTestConfiguration.standard.maximumCandidates
    )

    /// Frankfurt has none: its ping never answers in the scripted run.
    public static let pingResults: [Server.ID: PingResult] = [
        amsterdam.id: PingResult(rtts: milliseconds(6.4, 5.9, 6.1, 6.3, 6.0), sent: 5),
        homelab.id: PingResult(rtts: milliseconds(5.8, 6.2, 5.9), sent: 5),
        pragueLow.id: sharedHostResult,
        pragueHigh.id: sharedHostResult,
        vienna.id: .noReply(sent: 5)
    ]

    /// A TCP-slow-start-like ramp that levels off at `peakMbps`, with a small repeatable wobble.
    /// One sample per `interval`, the last one exactly at `duration`.
    public static func samples(peakMbps: Double, duration: Duration, interval: Duration) -> [ThroughputSample] {
        let count = max(Int((duration.inSeconds / interval.inSeconds).rounded()), 1)
        var totalBytes: Int64 = 0

        return (1 ... count).map { index in
            let elapsed = interval * index
            let seconds = elapsed.inSeconds
            let current = peakMbps * (1 - exp(-seconds / 1.2)) * (1 + 0.04 * sin(seconds * 3.1))
            totalBytes += Int64(current * 1_000_000 / 8 * interval.inSeconds)
            return ThroughputSample(
                elapsed: elapsed,
                totalBytes: totalBytes,
                currentMbps: current,
                averageMbps: Double(totalBytes) * 8 / 1_000_000 / seconds
            )
        }
    }

    /// The peak split over `count` streams, each a little off the even share, as real streams are. Retransmits for
    /// download only: the app can't read its own TCP counters, so upload has none.
    public static func streams(peakMbps: Double, count: Int, direction: TransferDirection) -> [StreamStat] {
        let share = peakMbps / Double(max(count, 1))
        return (0 ..< count).map { index in
            StreamStat(
                mbps: share * (1 + 0.08 * sin(Double(index) * 2.3)),
                retransmits: direction == .download ? (index * 7) % 5 : nil
            )
        }
    }

    /// The ping result for a host: one entry per host, as the real pings are per host.
    public static func pingResult(forHost host: String) -> PingResult? {
        servers.first { $0.host == host }.flatMap { pingResults[$0.id] }
    }
}

private extension Fixtures {
    static let frankfurt = Server(
        name: "Demo Frankfurt", host: "frankfurt.example.invalid", ports: 5201 ... 5210, source: .hosted
    )
    static let amsterdam = Server(
        name: "Demo Amsterdam", host: "amsterdam.example.invalid", ports: 5201 ... 5210, source: .hosted
    )
    static let homelab = Server(
        name: "Homelab", host: "homelab.example.invalid", ports: 5201 ... 5201, source: .saved
    )
    static let pragueLow = Server(
        name: "Demo Prague", host: "prague.example.invalid", ports: 5201 ... 5205, source: .hosted
    )
    static let pragueHigh = Server(
        name: "Demo Prague 2", host: "prague.example.invalid", ports: 5206 ... 5210, source: .hosted
    )
    static let vienna = Server(
        name: "Demo Vienna", host: "vienna.example.invalid", ports: 5201 ... 5210, source: .hosted
    )

    /// The two Prague ranges are one host, pinged once, so they share one result.
    static let sharedHostResult = PingResult(rtts: milliseconds(5.2, 5.0, 5.4, 5.1, 5.3), sent: 5)

    static func milliseconds(_ values: Double...) -> [Duration] {
        values.map { .microseconds(Int64(($0 * 1000).rounded())) }
    }
}
