//
//  IPerf3Error.swift
//  IPerf3
//
//  Created by Premysl Vlcek on 28.11.2026.
//

import Foundation

/// What can go wrong in the iperf3 protocol itself. Network errors stay what the network layer threw.
public enum IPerf3Error: Error, Sendable, Equatable {
    /// `ACCESS_DENIED`: the server is running another test. Another port of the same host may be free.
    case serverBusy
    /// `SERVER_ERROR`: iperf3's own error number (`i_errno`, e.g. 7 for a block size it won't accept) and the
    /// server's `errno` at the time, 0 when there was none.
    case serverError(code: Int32, systemError: Int32)
    /// The server ended the test on its own (`SERVER_TERMINATE`).
    case serverTerminated
    /// A state byte the protocol doesn't allow at this point, or none iperf3 knows.
    case unexpectedState(UInt8)
    /// A JSON frame whose header or body doesn't parse.
    case malformedFrame
    /// A JSON frame longer than `JSONFrame.maximumBodyLength`.
    case frameTooLarge(Int)
    /// The server closed a connection in the middle of a message.
    case connectionClosed
    /// `finish()` was called on a session whose test isn't running: not started, failed or already ended.
    case testNotRunning
    /// Server side: the client ended the test on its own (`CLIENT_TERMINATE`), as iperf3's client does on Ctrl-C.
    case clientTerminated
    /// Server side: the request was refused with this `i_errno` (see `ServerLimits`); the client was told.
    case requestRefused(code: Int32)
    /// The server never answered the UDP data socket's connect datagram: UDP to it is most likely blocked.
    case udpNoReply
}

public extension IPerf3Error {
    /// The 8 bytes that follow a `serverError` state byte.
    static let serverErrorPayloadLength = 8

    /// Reads the two big-endian 32-bit numbers that follow a `serverError` state byte: `i_errno`, then `errno`.
    /// Nil unless `payload` is exactly 8 bytes.
    init?(serverErrorPayload payload: Data) {
        guard payload.count == Self.serverErrorPayloadLength else {
            return nil
        }

        let bytes = [UInt8](payload)
        let code = bytes[0 ..< 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let systemError = bytes[4 ..< 8].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        self = .serverError(code: Int32(bitPattern: code), systemError: Int32(bitPattern: systemError))
    }

    /// The 8 bytes a server writes after a `serverError` state byte: `code` (`i_errno`), then `systemError`, both
    /// big-endian.
    static func serverErrorPayload(code: Int32, systemError: Int32 = 0) -> Data {
        Data([code, systemError].flatMap { value in
            let bits = UInt32(bitPattern: value)
            return [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: bits >> $0) }
        })
    }
}
