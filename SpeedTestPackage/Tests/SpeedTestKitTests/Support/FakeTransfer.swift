//
//  FakeTransfer.swift
//  SpeedTestKitTests
//
//  Created by Premysl Vlcek on 01.10.2026.
//

import ConcurrencyExtras
import Foundation
import SpeedTestKit

/// One controllable transfer. `totalBytes()` returns `bytesPerRead × n` on its n-th call, so with an
/// `ImmediateClock` (one read per tick) every sample is known in advance.
final class FakeTransfer: Sendable {
    enum FirstByte: Sendable {
        /// Returns at once.
        case immediate
        /// Suspends until the handle is cancelled (or the calling task is), then throws `URLError(.cancelled)`.
        case never
        /// Throws this error at once, as if every connection failed.
        case fails(any Error)
        /// Suspends until the handle is cancelled, then ends with this result: a real error or a late byte that
        /// lands just as the stall timeout cancels the connections.
        case whenCancelled(Result<Void, any Error>)
    }

    enum Finish: Sendable {
        /// Returns at once, with no per-stream results.
        case immediate
        /// Returns at once with these per-stream results.
        case streams([StreamStat])
        /// Never answers: suspends until the calling task is cancelled.
        case never
    }

    /// The calls that end a transfer, in order.
    enum Ending: Sendable, Equatable {
        case finish
        case cancel
    }

    private struct State {
        var reads = 0
        var isCancelled = false
        var waiter: CheckedContinuation<Void, any Error>?
        var endings: [Ending] = []
    }

    let firstByteBehavior: FirstByte
    let finishBehavior: Finish
    let bytesPerRead: Int64
    /// `isAlive()` returns false once `totalBytes()` has been read this many times. nil means always alive.
    let aliveForReads: Int?
    /// Already counted when the first byte arrives, on top of `bytesPerRead × n`.
    let bytesAtFirstByte: Int64
    /// Counted all at once by the first sample after t0 and kept from then on, like the chunk per connection the
    /// network stack takes at the start of an upload.
    let headStart: Int64
    private let state = LockIsolated(State())
    private let cancellations: AsyncStream<Void>.Continuation
    /// Yields once for every `cancel()` call.
    let cancelled: AsyncStream<Void>

    init(
        firstByte: FirstByte = .immediate,
        finish: Finish = .immediate,
        // 1.25 MB per read: at the standard sample interval, a steady 40 Mbps.
        bytesPerRead: Int64 = 1_250_000,
        aliveForReads: Int? = nil,
        bytesAtFirstByte: Int64 = 0,
        headStart: Int64 = 0
    ) {
        self.bytesAtFirstByte = bytesAtFirstByte
        self.headStart = headStart
        self.firstByteBehavior = firstByte
        finishBehavior = finish
        self.bytesPerRead = bytesPerRead
        self.aliveForReads = aliveForReads
        (cancelled, cancellations) = AsyncStream.makeStream()
    }

    var handle: TransferHandle {
        TransferHandle(
            firstByte: { try await self.waitForFirstByte() },
            totalBytes: { self.read() },
            isAlive: { self.isAlive },
            finish: { await self.finish() },
            cancel: { self.cancel() }
        )
    }

    var endings: [Ending] {
        state.value.endings
    }

    /// Matches the handle's contract: false once every connection has failed or been cancelled.
    private var isAlive: Bool {
        switch firstByteBehavior {
        case .fails:
            false

        case .never, .whenCancelled:
            !state.value.isCancelled

        case .immediate:
            aliveForReads.map { state.value.reads < $0 } ?? true
        }
    }

    private func read() -> Int64 {
        guard case .immediate = firstByteBehavior else {
            return 0
        }
        let count = state.withValue {
            $0.reads += 1
            return $0.reads
        }
        // The first read is the one at t0.
        return bytesAtFirstByte + (count > 1 ? headStart : 0) + Int64(count) * bytesPerRead
    }

    private func waitForFirstByte() async throws {
        switch firstByteBehavior {
        case .immediate:
            return

        case let .fails(error):
            throw error

        case .never, .whenCancelled:
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    let resumeNow = state.withValue {
                        guard !$0.isCancelled else {
                            return true
                        }
                        $0.waiter = continuation
                        return false
                    }
                    if resumeNow {
                        continuation.resume(throwing: URLError(.cancelled))
                    }
                }
            } onCancel: {
                self.resumeWaiter()
            }
        }
    }

    private func finish() async -> [StreamStat] {
        state.withValue { $0.endings.append(.finish) }
        switch finishBehavior {
        case .immediate:
            return []

        case let .streams(streams):
            return streams

        case .never:
            // A stream nobody yields to: iterating it ends only when the task is cancelled.
            let (never, continuation) = AsyncStream<Void>.makeStream()
            for await _ in never {}
            continuation.finish()
            // Only reached once cancelled; a meter that used it would show this impossible speed.
            return [StreamStat(mbps: -1, retransmits: nil)]
        }
    }

    private func cancel() {
        state.withValue { $0.endings.append(.cancel) }
        cancellations.yield()
        resumeWaiter()
    }

    private func resumeWaiter() {
        let waiter = state.withValue { state in
            state.isCancelled = true
            defer { state.waiter = nil }
            return state.waiter
        }
        if case let .whenCancelled(result) = firstByteBehavior {
            waiter?.resume(with: result)
        } else {
            waiter?.resume(throwing: URLError(.cancelled))
        }
    }
}

/// Hands out prepared transfers in order, one per `start` call, and records every call.
final class FakeTransferService: Sendable {
    struct Start: Equatable, Sendable {
        let host: String
        let port: UInt16
        let direction: TransferDirection
    }

    private let queue: LockIsolated<[FakeTransfer]>
    private let log = LockIsolated<[(start: Start, transfer: FakeTransfer)]>([])
    /// What each start asked of the server, in order.
    let configurations = LockIsolated<[TransferConfiguration]>([])

    /// When `transfers` runs out, every further call gets a fresh `FakeTransfer()`.
    init(_ transfers: [FakeTransfer] = []) {
        queue = LockIsolated(transfers)
    }

    var starts: [Start] {
        log.value.map(\.start)
    }

    var transfers: [FakeTransfer] {
        log.value.map(\.transfer)
    }

    var service: TransferService {
        TransferService(start: { host, port, direction, configuration in
            self.configurations.withValue { $0.append(configuration) }
            let transfer = self.queue.withValue { $0.isEmpty ? FakeTransfer() : $0.removeFirst() }
            self.log.withValue {
                $0.append((Start(host: host, port: port, direction: direction), transfer))
            }
            return transfer.handle
        })
    }
}
