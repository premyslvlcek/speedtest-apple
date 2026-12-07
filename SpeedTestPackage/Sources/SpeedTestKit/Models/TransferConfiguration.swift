//
//  TransferConfiguration.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 01.10.2026.
//

/// How the transfer service loads the line. Tuned on a device.
public struct TransferConfiguration: Sendable, Equatable {
    /// Parallel data connections (iperf3's `-P`).
    public let connections: Int
    /// The test length an iperf3 server is told. Longer than the transfer: the meter ends the test itself, and the
    /// server only uses this to give up on a client that never does.
    public let iperf3TestSeconds: Int
    /// Sent as `client_version`: the iperf3 release the protocol was captured from. The server only logs it.
    public let iperf3ClientVersion = "3.22.1"
    /// iperf3 closes its port after every test and opens it again, so the upload that follows a download can be
    /// turned away for a moment (`ConnectRetry`). Its start is tried this many times in all, `iperf3RetryDelay`
    /// apart; the meter's stall timeout still bounds the whole start.
    public let iperf3ConnectAttempts = 5
    public let iperf3RetryDelay: Duration = .milliseconds(250)

    /// The server's test length is the transfer's plus this much, for the start and the ending.
    public static let iperf3SecondsBeyondTransfer = 15

    public init(connections: Int = TestOptions.standard.streams, transferSeconds: Int = 15) {
        self.connections = connections
        iperf3TestSeconds = transferSeconds + Self.iperf3SecondsBeyondTransfer
    }
}
