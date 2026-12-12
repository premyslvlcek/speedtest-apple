//
//  SpeedTestConfiguration.swift
//  LopecastKit
//
//  Created by Premysl Vlcek on 01.10.2026.
//

import ICMP

/// The numbers that shape a run: timeouts, counts and sampling. Ping details sit in `PingConfiguration`, which this
/// holds; the streams and the transfers' lengths are the run's `TestOptions`.
public struct SpeedTestConfiguration: Sendable, Equatable {
    /// The remote server list and the address lookup. Short: the built-in list is always there to fall back on.
    public let catalogTimeout: Duration = .seconds(3)
    /// The most servers a run pings, in the catalog's order.
    public let maximumCandidates = 10
    public let ping = PingConfiguration.standard
    /// Servers with at least this many replies rank first.
    public let minimumReplies = 3
    /// Left out of the upload's samples and average: upload bytes count as the network stack takes them, ahead of the
    /// line (DESIGN §4).
    public let uploadWarmUp: Duration = .seconds(1)
    public let sampleInterval: Duration = .milliseconds(250)
    /// The pings while a transfer runs: one per sample interval, each given up after a second.
    public let loadedPingInterval: Duration = .milliseconds(250)
    public let loadedPingTimeout: Duration = .seconds(1)
    public let speedWindow: Duration = .seconds(1)
    /// No first byte after this long means failover. An iperf3 start takes about ten round trips (DNS, the control
    /// connection, the parameters, four data connections one after another, the test's start), about 6 s on a
    /// satellite link, and a server between two tests can turn the start away for up to a second.
    public let stallTimeout: Duration = .seconds(10)
    /// Each UDP direction runs this long, at the options' rate.
    public let udpDuration: Duration = .seconds(5)
    /// A UDP download reports its loss this often.
    public let udpInterval: Duration = .milliseconds(500)

    public init() {}

    public static let standard = SpeedTestConfiguration()
}
