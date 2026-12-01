//
//  SpeedTestConfiguration.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 01.10.2026.
//

import ICMP

/// The numbers that shape a run: timeouts, counts, durations and sampling. Transfer and ping details sit in
/// `TransferConfiguration` and `PingConfiguration`, which this holds.
public struct SpeedTestConfiguration: Sendable, Equatable {
    /// For a run that locates the device (`SpeedTest.locatesDevice`). Starts only once location permission is
    /// resolved, so the user reading the dialog never times out.
    public let locationTimeout: Duration = .seconds(10)
    /// The remote server list and the address lookup. Short: the built-in list is always there to fall back on.
    public let catalogTimeout: Duration = .seconds(3)
    /// The most servers a run pings, in the catalog's order.
    public let maximumCandidates = 10
    public let ping = PingConfiguration.standard
    /// Servers with at least this many replies rank first.
    public let minimumReplies = 3
    public let downloadDuration: Duration = .seconds(15)
    /// Shorter than the download, to keep a whole run under about 30 s.
    public let uploadDuration: Duration = .seconds(10)
    /// Left out of the upload's samples and average: upload bytes count as the network stack takes them, ahead of the
    /// line (DESIGN §4).
    public let uploadWarmUp: Duration = .seconds(1)
    public let sampleInterval: Duration = .milliseconds(250)
    public let speedWindow: Duration = .seconds(1)
    /// No first byte after this long means failover. An iperf3 start takes about ten round trips (DNS, the control
    /// connection, the parameters, four data connections one after another, the test's start), about 6 s on a
    /// satellite link, and a server between two tests can turn the start away for up to a second.
    public let stallTimeout: Duration = .seconds(10)
    public let transfer = TransferConfiguration()

    public init() {}

    public static let standard = SpeedTestConfiguration()
}
