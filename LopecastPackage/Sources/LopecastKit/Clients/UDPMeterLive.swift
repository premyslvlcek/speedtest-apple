//
//  UDPMeterLive.swift
//  LopecastKit
//
//  Created by Premysl Vlcek on 12.12.2026.
//

import Dependencies
import ICMP
import IPerf3
import os

public extension UDPMeter {
    /// The meter on iperf3's UDP test, timed on the registered `continuousClock`, resolved when this value is created.
    static var live: UDPMeter {
        @Dependency(\.continuousClock) var clock

        let measurement = UDPMeasurement(clock: clock, configuration: .standard)
        return UDPMeter(measure: { host, port, direction, mbps in
            measurement.run(on: host, port: port, direction, mbps: mbps)
        })
    }
}

public extension UDPFailure {
    /// `nil` for cancellation, which is Stop and ends quietly.
    static func mapping(_ error: any Error) -> UDPFailure? {
        if error is CancellationError {
            return nil
        }
        if let failure = error as? UDPFailure {
            return failure
        }
        return error as? IPerf3Error == .udpNoReply ? .blocked : .failed
    }
}

/// The live meter's logic: one iperf3 UDP test, started like a TCP one (retried while the port reopens after the
/// test before, bounded by the stall timeout), then read every 0.5 s.
struct UDPMeasurement: Sendable {
    let clock: any Clock<Duration>
    let configuration: SpeedTestConfiguration

    func run(
        on host: String,
        port: UInt16,
        _ direction: TransferDirection,
        mbps: Int
    ) -> AsyncThrowingStream<UDPMeterEvent, any Error> {
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: UDPMeterEvent.self, throwing: (any Error).self)
        let measurement = Task {
            do {
                try await measure(on: host, port: port, direction, mbps: mbps) { continuation.yield($0) }
                continuation.finish()
            } catch {
                continuation.finish(throwing: Task.isCancelled ? nil : UDPFailure.mapping(error) ?? .failed)
            }
        }
        continuation.onTermination = { _ in
            measurement.cancel()
        }
        return stream
    }

    private func measure(
        on host: String,
        port: UInt16,
        _ direction: TransferDirection,
        mbps: Int,
        onEvent: @escaping @Sendable (UDPMeterEvent) -> Void
    ) async throws {
        let transfer = TransferConfiguration()
        let parameters = TestParameters(
            transport: .udp(bitsPerSecond: mbps * 1_000_000),
            direction: direction == .download ? .download : .upload,
            parallelStreams: 1,
            durationSeconds: Int(configuration.udpDuration.inSeconds)
                + TransferConfiguration.iperf3SecondsBeyondTransfer,
            blockSize: TestParameters.defaultDatagramSize,
            clientVersion: transfer.iperf3ClientVersion,
            // The upload's receiver is the server: its report is the only place its loss per second can be read.
            asksForServerOutput: direction == .upload
        )
        let current = OSAllocatedUnfairLock<ClientSession?>(initialState: nil)
        defer { current.withLock { $0 }?.cancel() }

        let clock = clock
        let session = try await within(configuration.stallTimeout) {
            let session = try await ConnectRetry.run(
                attempts: transfer.iperf3ConnectAttempts,
                delay: transfer.iperf3RetryDelay,
                clock: clock
            ) {
                let session = ClientSession(host: host, port: port, parameters: parameters, clock: clock)
                current.withLock { $0 = session }
                try await session.start()
                return session
            }
            try await session.waitForFirstByte()
            return session
        }

        try await readIntervals(of: session, direction, onEvent: onEvent)
        let results = try? await within(configuration.stallTimeout) { try await session.finish() }
        switch direction {
        case .download:
            // The phone counted: the server's answer isn't needed.
            let ledger = session.udpReceived
            onEvent(.result(
                UDPResult(jitterMilliseconds: ledger.jitter * 1000, lost: ledger.lost, packets: ledger.packets),
                intervals: []
            ))

        case .upload:
            guard let stream = results?.streams.first else {
                throw UDPFailure.failed
            }

            let result = UDPResult(
                jitterMilliseconds: stream.jitter * 1000,
                lost: stream.errors,
                packets: stream.packets
            )
            onEvent(.result(result, intervals: Self.intervals(serverOutput: results?.serverOutputText, total: result)))
        }
    }

    /// Every 0.5 s until the end; a download reports the loss over each.
    private func readIntervals(
        of session: ClientSession,
        _ direction: TransferDirection,
        onEvent: @Sendable (UDPMeterEvent) -> Void
    ) async throws {
        let stopwatch = Stopwatch(clock: clock)
        let ticks = Int((configuration.udpDuration / configuration.udpInterval).rounded())
        var previous = session.udpReceived
        for tick in 1 ... ticks {
            let target = configuration.udpInterval * tick
            let wait = target - stopwatch.elapsed()
            if wait > .zero {
                try await clock.sleep(for: wait)
            }
            try Task.checkCancellation()
            guard session.isAlive else {
                throw UDPFailure.failed
            }
            guard direction == .download else {
                continue
            }

            let now = session.udpReceived
            onEvent(.interval(UDPLossInterval(
                start: (configuration.udpInterval * (tick - 1)).inSeconds,
                end: target.inSeconds,
                // A late datagram takes a loss back, which can make one interval's count go down.
                lost: max(now.lost - previous.lost, 0),
                packets: now.packets - previous.packets
            )))
            previous = now
        }
    }

    /// The server's report per second; one interval for the whole upload when it sent none this can read.
    static func intervals(serverOutput: String?, total: UDPResult) -> [UDPLossInterval] {
        let reported = UDPInterval.intervals(fromServerOutput: serverOutput ?? "").map { interval in
            UDPLossInterval(start: interval.start, end: interval.end, lost: interval.lost, packets: interval.packets)
        }
        guard reported.isEmpty else {
            return reported
        }

        return [UDPLossInterval(
            start: 0,
            end: SpeedTestConfiguration.standard.udpDuration.inSeconds,
            lost: total.lost,
            packets: total.packets
        )]
    }

    /// `operation`, or `UDPFailure.failed` once `timeout` has passed; the operation is cancelled either way.
    private func within<T: Sendable>(
        _ timeout: Duration,
        _ operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let clock = clock
        return try await withThrowingTaskGroup(of: T?.self) { group in
            group.addTask {
                try await operation()
            }
            group.addTask {
                try await clock.sleep(for: timeout)
                return nil
            }
            defer { group.cancelAll() }
            guard let first = try await group.next(), let value = first else {
                throw UDPFailure.failed
            }

            return value
        }
    }
}
