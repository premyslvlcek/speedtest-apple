//
//  ConnectRetry.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 01.12.2026.
//

import IPerf3
import Network

/// Tries again when the server turns the connection away. iperf3 closes its port after every test and opens it
/// again, so a test that starts right after another one is turned away for a moment: refused, or accepted by the old
/// port and then dropped. Every other error ends it at once.
enum ConnectRetry {
    /// Runs `operation` up to `attempts` times in all, waiting `delay` on `clock` after each time it was turned
    /// away. Throws the last error, and `CancellationError` if the task is cancelled while it waits.
    static func run<T: Sendable>(
        attempts: Int,
        delay: Duration,
        clock: any Clock<Duration>,
        _ operation: () async throws -> T
    ) async throws -> T {
        var attempt = 1
        while true {
            do {
                return try await operation()
            } catch where attempt < attempts && isTurnedAway(error) {
                attempt += 1
                try await clock.sleep(for: delay)
            }
        }
    }

    /// The server refused the connection, reset it, or closed it before the protocol got going. Only meant for errors
    /// from setting a test up: once it runs, a closed connection is a lost one.
    static func isTurnedAway(_ error: any Error) -> Bool {
        if case .posix(.ECONNREFUSED) = error as? NWError {
            return true
        }
        if case .posix(.ECONNRESET) = error as? NWError {
            return true
        }
        if case .posix(.EPIPE) = error as? NWError {
            return true
        }
        return error as? IPerf3Error == .connectionClosed
    }
}
