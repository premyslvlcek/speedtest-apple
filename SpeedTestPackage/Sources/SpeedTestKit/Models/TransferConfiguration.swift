//
//  TransferConfiguration.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 01.10.2026.
//

/// How the transfer service loads the line. Tuned on a device.
public struct TransferConfiguration: Sendable, Equatable {
    /// Parallel connections to the one server. The web client uses 6 to one server, 12 across four.
    public let connections = 4
    /// `?size=` for each `/download` request: 50 MB, what Ubiquiti's own web client starts with.
    public let downloadRequestBytes = 50_000_000
    /// One random buffer, allocated once and sent again and again with `POST /upload`.
    public let uploadBodyBytes = 8_000_000
    /// iperf3's own default port, for a server whose address names none.
    public let iperf3Port: UInt16 = 5201
    /// The test length an iperf3 server is told. Longer than either transfer: the meter ends the test itself, and the
    /// server only uses this to give up on a client that never does.
    public let iperf3TestSeconds = 30
    /// Sent as `client_version`: the iperf3 release the protocol was captured from. The server only logs it.
    public let iperf3ClientVersion = "3.22.1"
    /// iperf3 closes its port after every test and opens it again, so the upload that follows a download can be
    /// turned away for a moment (`ConnectRetry`). Its start is tried this many times in all, `iperf3RetryDelay`
    /// apart; the meter's stall timeout still bounds the whole start.
    public let iperf3ConnectAttempts = 5
    public let iperf3RetryDelay: Duration = .milliseconds(250)

    public init() {}
}
