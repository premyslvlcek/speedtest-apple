//
//  Connection+Control.swift
//  IPerf3
//
//  Created by Premysl Vlcek on 11.12.2026.
//

import Foundation

/// The messages on a control connection, shared by the client and the server side.
extension Connection {
    func send(_ state: ProtocolState) async throws {
        try await send(Data([state.byte]))
    }

    func receiveState() async throws -> ProtocolState {
        guard let byte = try await receive(exactly: 1).first else {
            throw IPerf3Error.connectionClosed
        }
        guard let state = ProtocolState(byte: byte) else {
            throw IPerf3Error.unexpectedState(byte)
        }

        return state
    }

    /// Reads one JSON frame and returns its body.
    func receiveFrame() async throws -> Data {
        let length = try await JSONFrame.bodyLength(header: receive(exactly: JSONFrame.headerLength))
        return try await receive(exactly: length)
    }

    /// Writes `value` as one JSON frame.
    func sendFrame(_ value: some Encodable) async throws {
        try await send(JSONFrame.encode(JSONEncoder().encode(value)))
    }
}

extension Duration {
    var seconds: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}

extension Data {
    /// `count` random bytes: the block a sender writes over and over.
    static func randomBlock(count: Int) -> Data {
        var data = Data(count: count)
        data.withUnsafeMutableBytes { buffer in
            guard let base = buffer.baseAddress else {
                return
            }

            arc4random_buf(base, buffer.count)
        }
        return data
    }
}
