//
//  StreamLedger.swift
//  IPerf3
//
//  Created by Premysl Vlcek on 29.11.2026.
//

/// The bookkeeping of a test's data connections: the bytes each one moved, when the first byte came, and whether
/// one was lost. Pure, so these rules are tested without a network.
struct StreamLedger: Sendable, Equatable {
    /// The bytes per data connection, in the order the connections were opened.
    private(set) var bytes: [Int64]
    private(set) var hasFirstByte = false
    /// Counting has ended: the test was finished or cancelled.
    private(set) var isStopped = false
    private(set) var hasLostStream = false

    init(streams: Int) {
        bytes = Array(repeating: 0, count: streams)
    }

    var totalBytes: Int64 {
        bytes.reduce(0, +)
    }

    /// Every data connection is still going and counting hasn't ended.
    var isAlive: Bool {
        !isStopped && !hasLostStream
    }

    /// Counts bytes moved on the data connection at `stream`. Bytes after the test stopped don't count: they're
    /// left over after `testEnd`. Returns `true` when these are the test's first bytes.
    mutating func count(_ count: Int64, stream: Int) -> Bool {
        guard count > 0, !isStopped, bytes.indices.contains(stream) else {
            return false
        }

        bytes[stream] += count
        guard !hasFirstByte else {
            return false
        }

        hasFirstByte = true
        return true
    }

    /// A data connection failed or the server closed it. Once the test has stopped, that's just its end.
    mutating func loseStream() {
        guard !isStopped else {
            return
        }

        hasLostStream = true
    }

    mutating func stop() {
        isStopped = true
    }
}
