//
//  DatagramInbox.swift
//  IPerf3
//
//  Created by Premysl Vlcek on 12.12.2026.
//

import Foundation
import os

/// Datagrams waiting to be read one at a time, for the UDP handshake. Unlike a read on the connection itself, a
/// waiting `next()` can be cancelled without closing the socket, so a try that timed out leaves it open for the next.
final class DatagramInbox: Sendable {
    private struct State {
        var queued: [Data] = []
        var waiters: [(id: UInt64, continuation: CheckedContinuation<Data, any Error>)] = []
        var nextID: UInt64 = 0
        var isClosed = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func deliver(_ datagram: Data) {
        let waiter = state.withLock { state -> CheckedContinuation<Data, any Error>? in
            guard !state.isClosed else {
                return nil
            }
            guard !state.waiters.isEmpty else {
                state.queued.append(datagram)
                return nil
            }

            return state.waiters.removeFirst().continuation
        }
        waiter?.resume(returning: datagram)
    }

    /// Ends every wait with `IPerf3Error.connectionClosed`; later datagrams are dropped.
    func close() {
        let waiters = state.withLock { state in
            state.isClosed = true
            state.queued = []
            defer { state.waiters = [] }
            return state.waiters.map(\.continuation)
        }
        waiters.forEach { $0.resume(throwing: IPerf3Error.connectionClosed) }
    }

    /// The next datagram. Throws `CancellationError` when the waiting task is cancelled, and
    /// `IPerf3Error.connectionClosed` once the inbox is closed.
    func next() async throws -> Data {
        let id = state.withLock { state in
            defer { state.nextID += 1 }
            return state.nextID
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, any Error>) in
                let immediate: Result<Data, any Error>? = state.withLock { state in
                    if Task.isCancelled {
                        return .failure(CancellationError())
                    }
                    if state.isClosed {
                        return .failure(IPerf3Error.connectionClosed)
                    }
                    if !state.queued.isEmpty {
                        return .success(state.queued.removeFirst())
                    }
                    state.waiters.append((id, continuation))
                    return nil
                }
                if let immediate {
                    continuation.resume(with: immediate)
                }
            }
        } onCancel: {
            let waiter = state.withLock { state -> CheckedContinuation<Data, any Error>? in
                guard let index = state.waiters.firstIndex(where: { $0.id == id }) else {
                    return nil
                }

                return state.waiters.remove(at: index).continuation
            }
            waiter?.resume(throwing: CancellationError())
        }
    }
}
