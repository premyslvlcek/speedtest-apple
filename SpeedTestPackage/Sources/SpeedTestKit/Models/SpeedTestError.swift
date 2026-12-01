//
//  SpeedTestError.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 01.10.2026.
//

/// The only errors a run ends with: the transfer meter and the reducer map everything else to one of these.
/// Cancellation isn't one of them: Stop ends a run quietly.
public enum SpeedTestError: Error, Sendable, Equatable {
    case offline
    case noServers
    /// Every port the run tried was running someone else's test.
    case serverBusy
    /// A transfer couldn't run: the download's first choice and its failover never got a first byte, or the upload
    /// couldn't start.
    case transferFailed
    /// After the first byte, the network went away or its primary interface changed.
    case networkChanged
    /// A data connection failed after the first byte.
    case connectionLost

    /// Interruptions end a run that already has a partial result.
    public var isInterruption: Bool {
        switch self {
        case .connectionLost, .networkChanged:
            true

        case .noServers, .offline, .serverBusy, .transferFailed:
            false
        }
    }
}
