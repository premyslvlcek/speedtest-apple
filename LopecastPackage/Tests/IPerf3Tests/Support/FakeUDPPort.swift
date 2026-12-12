//
//  FakeUDPPort.swift
//  IPerf3Tests
//
//  Created by Premysl Vlcek on 12.12.2026.
//

import Foundation
@testable import IPerf3
import Network
import os

/// The UDP side of `FakeServer`: a listener on the same port number, for a UDP test's data socket.
final class FakeUDPPort: Sendable {
    private let listener: NWListener
    private let inbox: OSAllocatedUnfairLock<(connection: Connection?, waiter: CheckedContinuation<Connection, Never>?)>

    private init(
        listener: NWListener,
        inbox: OSAllocatedUnfairLock<(connection: Connection?, waiter: CheckedContinuation<Connection, Never>?)>
    ) {
        self.listener = listener
        self.inbox = inbox
    }

    static func start(port: UInt16) async throws -> FakeUDPPort {
        let parameters = NWParameters.udp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port) ?? .any)
        let listener = try NWListener(using: parameters)
        let inbox = OSAllocatedUnfairLock<(connection: Connection?, waiter: CheckedContinuation<Connection, Never>?)>(
            initialState: (nil, nil)
        )
        listener.newConnectionHandler = { connection in
            let connection = Connection(connection)
            let waiter = inbox.withLock { inbox in
                guard let waiter = inbox.waiter else {
                    inbox.connection = connection
                    return CheckedContinuation<Connection, Never>?.none
                }

                inbox.waiter = nil
                return waiter
            }
            waiter?.resume(returning: connection)
        }
        try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, any Error>) in
            let resumed = OSAllocatedUnfairLock(initialState: false)
            listener.stateUpdateHandler = { state in
                let result: Result<Void, any Error>? = switch state {
                case .ready:
                    .success(())

                case let .failed(error):
                    .failure(error)

                default:
                    nil
                }
                guard let result, resumed.withLock({ resumed in
                    defer { resumed = true }
                    return !resumed
                }) else {
                    return
                }

                ready.resume(with: result)
            }
            listener.start(queue: DispatchQueue(label: "IPerf3Tests.FakeUDPPort"))
        }
        return FakeUDPPort(listener: listener, inbox: inbox)
    }

    /// The client's data socket, ready, once its first datagram has arrived.
    func accept() async throws -> Connection {
        let connection = await withCheckedContinuation { (continuation: CheckedContinuation<Connection, Never>) in
            let ready = inbox.withLock { inbox in
                guard let connection = inbox.connection else {
                    inbox.waiter = continuation
                    return Connection?.none
                }

                return connection
            }
            if let ready {
                continuation.resume(returning: ready)
            }
        }
        try await connection.open()
        return connection
    }

    func stop() {
        listener.cancel()
    }
}

extension Connection {
    func receiveDatagram() async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            connection.receiveMessage { data, _, _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: data ?? Data())
                }
            }
        }
    }
}
