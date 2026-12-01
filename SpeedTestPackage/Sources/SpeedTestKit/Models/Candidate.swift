//
//  Candidate.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 01.10.2026.
//

import ICMP

/// A server picked for pinging.
public struct Candidate: Sendable, Equatable, Identifiable {
    public let server: Server
    public var ping: PingState

    public var id: Server.ID {
        server.id
    }

    public init(server: Server, ping: PingState = .pending) {
        self.server = server
        self.ping = ping
    }
}

public extension Candidate {
    /// The ping result, once it has arrived.
    var pingResult: PingResult? {
        guard case let .finished(result) = ping else {
            return nil
        }
        return result
    }
}
