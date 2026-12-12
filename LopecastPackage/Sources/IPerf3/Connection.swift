//
//  Connection.swift
//  IPerf3
//
//  Created by Premysl Vlcek on 29.11.2026.
//

import Foundation
import Network
import os

/// One TCP connection, with async calls over `NWConnection`'s callbacks. Each connection runs on its own queue, so
/// parallel data connections don't wait on each other. Cancelling the task of a pending call cancels the connection.
struct Connection: Sendable {
    let connection: NWConnection
    private let queue: DispatchQueue

    /// A connection to `host`, not started yet: `open()` starts it.
    init(host: String, port: UInt16, noDelay: Bool) {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = noDelay
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port) ?? .any)
        self.init(NWConnection(to: endpoint, using: NWParameters(tls: nil, tcp: tcp)))
    }

    /// A UDP data socket to `host`, not started yet: `open()` starts it.
    init(udpHost host: String, port: UInt16) {
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port) ?? .any)
        self.init(NWConnection(to: endpoint, using: .udp))
    }

    /// Wraps a connection that isn't started yet, such as one a listener accepted.
    init(_ connection: NWConnection) {
        self.connection = connection
        queue = DispatchQueue(label: "IPerf3.Connection")
    }

    /// Starts the connection and returns once it's ready. A connection that can't be made now (refused, no route)
    /// fails at once with its error instead of waiting for the network to change, as `NWConnection` would.
    func open() async throws {
        let pending = OSAllocatedUnfairLock<CheckedContinuation<Void, any Error>?>(initialState: nil)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }

                pending.withLock { $0 = continuation }
                connection.stateUpdateHandler = { state in
                    let result: Result<Void, any Error>? = switch state {
                    case .ready:
                        .success(())

                    case let .failed(error), let .waiting(error):
                        .failure(error)

                    case .cancelled:
                        .failure(CancellationError())

                    case .preparing, .setup:
                        nil

                    @unknown default:
                        nil
                    }
                    guard let result, let continuation = pending.withLock({ $0.take() }) else {
                        return
                    }

                    continuation.resume(with: result)
                }
                connection.start(queue: queue)
            }
        } onCancel: {
            connection.cancel()
        }
    }

    /// Returns once `NWConnection` has taken the data: it's on its way, not yet received.
    func send(_ data: Data) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                connection.send(content: data, completion: .contentProcessed { error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                })
            }
        } onCancel: {
            connection.cancel()
        }
    }

    /// Reads exactly `count` bytes. Throws `IPerf3Error.connectionClosed` if the other side closes first.
    func receive(exactly count: Int) async throws -> Data {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, any Error>) in
                connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let data, data.count == count {
                        continuation.resume(returning: data)
                    } else {
                        continuation.resume(throwing: IPerf3Error.connectionClosed)
                    }
                }
            }
        } onCancel: {
            connection.cancel()
        }
    }

    func cancel() {
        connection.cancel()
    }

    /// The next datagram. Throws the connection's error, or `connectionClosed` when it ends.
    func receiveDatagram() async throws -> Data {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, any Error>) in
            connection.receiveMessage { data, _, _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let data {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: IPerf3Error.connectionClosed)
                }
            }
        }
    }

    /// Hands every datagram to `handle` as it arrives, until the connection fails or is cancelled; then calls
    /// `ended` once.
    func receiveDatagrams(_ handle: @escaping @Sendable (Data) -> Void, ended: @escaping @Sendable () -> Void) {
        connection.receiveMessage { data, _, _, error in
            if let data, !data.isEmpty {
                handle(data)
            }
            guard error == nil else {
                ended()
                return
            }

            receiveDatagrams(handle, ended: ended)
        }
    }
}

private extension Optional {
    /// Returns the value and leaves `nil`, so a continuation is resumed exactly once.
    mutating func take() -> Wrapped? {
        defer { self = nil }
        return self
    }
}
