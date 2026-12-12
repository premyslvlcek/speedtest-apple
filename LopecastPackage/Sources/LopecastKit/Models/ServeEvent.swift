//
//  ServeEvent.swift
//  LopecastKit
//
//  Created by Premysl Vlcek on 11.12.2026.
//

/// What serving reports: the port it listens on, then each client's test as it happens.
public enum ServeEvent: Sendable, Equatable {
    /// Listening, and advertised to nearby devices.
    case listening(port: UInt16)
    /// A client started a test and its first bytes moved.
    case testStarted(ServedTestInfo)
    /// A reading of one direction of the running test, every sample interval.
    case sample(ServedDirection, ThroughputSample)
    /// The client ended the test as iperf3 does.
    case testFinished(ServedTestResult)
    /// The test ended any other way; serving goes on.
    case testEnded(peer: String, ServedTestEnd)
    /// A second client was turned away while a test ran.
    case refusedBusy(peer: String)
}

/// One way the data of a served test flows, from this device's side.
public enum ServedDirection: Sendable, Equatable, CaseIterable {
    /// The client sends: iperf3's default.
    case received
    /// This device sends: the client's `-R`.
    case sent
}

/// The test a client asked for.
public struct ServedTestInfo: Sendable, Equatable {
    /// The client's address.
    public var peer: String
    /// One direction, or both for the client's `--bidir`.
    public var directions: [ServedDirection]
    /// Data connections per direction.
    public var streams: Int
    /// The length the client asked for.
    public var duration: Duration

    public init(peer: String, directions: [ServedDirection], streams: Int, duration: Duration) {
        self.peer = peer
        self.directions = directions
        self.streams = streams
        self.duration = duration
    }
}

/// A served test that ran to its end.
public struct ServedTestResult: Sendable, Equatable {
    public var info: ServedTestInfo
    /// The average speed the client sent at, nil when it didn't send.
    public var receivedMbps: Double?
    /// The average speed this device sent at, nil when it didn't send. Like an upload, without its first second.
    public var sentMbps: Double?
    /// From the first byte to the client's end of the test.
    public var duration: Duration
    /// A UDP test's jitter and loss as the receiving side counted them, this device's or the client's; `nil` for TCP.
    public var udp: UDPResult?

    public init(
        info: ServedTestInfo,
        receivedMbps: Double?,
        sentMbps: Double?,
        duration: Duration,
        udp: UDPResult? = nil
    ) {
        self.info = info
        self.receivedMbps = receivedMbps
        self.sentMbps = sentMbps
        self.duration = duration
        self.udp = udp
    }
}

/// How a served test ended when it didn't run to its end.
public enum ServedTestEnd: Sendable, Equatable {
    /// The request asked for something this server doesn't run (UDP, too long, …): iperf3's error number.
    case refused(code: Int32)
    /// The client gave up (`CLIENT_TERMINATE`).
    case clientGaveUp
    /// No first byte within the stall timeout, or no end within the test's length and the stall timeout after it.
    case timedOut
    /// A connection was lost, or the client broke the protocol.
    case failed
}

/// Why serving stopped.
public enum ServeError: Error, Sendable, Equatable {
    /// Another app listens on the port.
    case portInUse(UInt16)
    /// The user didn't allow the local network (iOS, and macOS 15 on).
    case localNetworkDenied
    /// The listener failed or stopped for another reason: no network, the app suspended.
    case stopped
}
