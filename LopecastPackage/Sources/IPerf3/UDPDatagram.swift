//
//  UDPDatagram.swift
//  IPerf3
//
//  Created by Premysl Vlcek on 12.12.2026.
//

import Foundation

/// The first datagrams of a UDP test: the client "connects" with one, so the server learns its address, and the
/// server answers. iperf3 writes them as 32-bit numbers chosen to read as text in a capture.
public enum UDPHandshake {
    /// "9876", from the client.
    public static let connect = Data("9876".utf8)
    /// "6789", from the server.
    public static let reply = Data("6789".utf8)
    /// 987654321 in little-endian order: what servers before iperf 3.17 answer.
    static let legacyReply = Data([0xB1, 0x68, 0xDE, 0x3A])

    public static func isReply(_ datagram: Data) -> Bool {
        datagram == reply || datagram == legacyReply
    }

    /// iperf3 sends its connect datagram once and fails if it's lost; a phone on Wi-Fi or cellular loses one now and
    /// then, so the client tries 3 times, 1 s apart. That recovers a lost connect only: iperf3's server answers the
    /// first one it gets and never again, so a lost reply still ends in `udpNoReply`.
    static let tries = 3
    static let retryInterval: Duration = .seconds(1)

    /// Sends the connect datagram and waits `retryInterval` for the reply, up to `tries` times. Other datagrams
    /// (the start of a download, ahead of a reply that was reordered) are skipped. Throws `IPerf3Error.udpNoReply`
    /// when no reply came.
    static func connect(
        clock: any Clock<Duration>,
        send: @escaping @Sendable () async throws -> Void,
        receive: @escaping @Sendable () async throws -> Data
    ) async throws {
        for _ in 0 ..< tries {
            try await send()
            let answered = try await withThrowingTaskGroup(of: Bool.self) { group in
                group.addTask {
                    while try await !isReply(receive()) {}
                    return true
                }
                group.addTask {
                    try await clock.sleep(for: retryInterval)
                    return false
                }
                defer { group.cancelAll() }
                return try await group.next() ?? false
            }
            if answered {
                return
            }
        }
        throw IPerf3Error.udpNoReply
    }
}

/// The 12 bytes at the start of every UDP test datagram, big-endian: when it was sent, in seconds and microseconds
/// of the sender's clock, and its number, counting from 1. The rest of the datagram is filler. (iperf3's `-64`
/// option widens the number to 64 bits; this client never asks for it.)
public struct UDPDatagramHeader: Sendable, Equatable {
    public static let length = 12

    public var seconds: UInt32
    public var microseconds: UInt32
    public var sequence: UInt32

    public init(seconds: UInt32, microseconds: UInt32, sequence: UInt32) {
        self.seconds = seconds
        self.microseconds = microseconds
        self.sequence = sequence
    }

    /// Stamped with a time on the sender's clock. Integer parts, not `time / .microseconds(1)`, which goes through a
    /// `Double` and can land a microsecond short.
    public init(sentAt time: Duration, sequence: UInt32) {
        let (seconds, attoseconds) = time.components
        self.init(
            seconds: UInt32(truncatingIfNeeded: seconds),
            microseconds: UInt32(truncatingIfNeeded: attoseconds / 1_000_000_000_000),
            sequence: sequence
        )
    }

    /// `nil` for a datagram too short to hold a header.
    public init?(datagram: Data) {
        guard datagram.count >= Self.length else {
            return nil
        }

        let start = datagram.startIndex
        func word(at offset: Int) -> UInt32 {
            datagram[(start + offset) ..< (start + offset + 4)].reduce(0) { $0 << 8 | UInt32($1) }
        }
        self.init(seconds: word(at: 0), microseconds: word(at: 4), sequence: word(at: 8))
    }

    /// When it was sent, in seconds on the sender's clock.
    public var sentAt: Double {
        Double(seconds) + Double(microseconds) / 1_000_000
    }

    /// Writes the header over the first 12 bytes of `datagram`.
    public func write(into datagram: inout Data) {
        let bytes = [seconds, microseconds, sequence].flatMap { word in
            [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: word >> $0) }
        }
        datagram.replaceSubrange(datagram.startIndex ..< datagram.startIndex + Self.length, with: bytes)
    }
}
