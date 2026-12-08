//
//  RunFakes.swift
//  SpeedTestFeatureTests
//
//  Created by Premysl Vlcek on 01.10.2026.
//

import Clocks
import ComposableArchitecture
import ConcurrencyExtras
import Foundation
import HistoryFeature
import ICMP
import Persistence
import SpeedTestKit

@testable import SpeedTestFeature

/// Dependency clients for a run, built per test. Each answers at once, so with `TestStore`'s serial executor
/// the actions arrive in a fixed order: one `pinged` per distinct host, in candidate order.
enum RunFakes {
    static func locator(_ outcome: LocationOutcome) -> Locator {
        Locator(locate: { _ in outcome })
    }

    /// Lists the given servers and counts how often it was asked.
    final class Catalog: Sendable {
        let loads = LockIsolated(0)
        private let servers: [Server]

        init(_ servers: [Server] = Fixtures.servers) {
            self.servers = servers
        }

        var client: ServerCatalog {
            ServerCatalog(servers: {
                self.loads.withValue { $0 += 1 }
                return self.servers
            })
        }
    }

    static func clientIPLookup(_ result: Result<ClientIP, any Error> = .success(Fixtures.clientIP)) -> ClientIPLookup {
        ClientIPLookup(lookUp: { try result.get() })
    }

    /// Records every entry a finished run saves.
    final class History: Sendable {
        private let entries = LockIsolated<[HistoryEntry]>([])

        var client: HistoryClient {
            HistoryClient(save: { entry in
                self.entries.withValue { $0.append(entry) }
            })
        }

        /// What was saved, once the store's effects have finished: the save runs in an effect, after the action
        /// that finishes the run.
        func saved(_ store: TestStoreOf<SpeedTest>) async -> [HistoryEntry] {
            await store.finish()
            return entries.value
        }
    }

    /// Answers with the fixture result for each host and records the hosts it was asked about.
    final class Pings: Sendable {
        let hosts = LockIsolated<[String]>([])
        private let result: @Sendable (String) -> PingResult

        init(result: @escaping @Sendable (String) -> PingResult = { Fixtures.pingResult(forHost: $0) ?? .noReply(sent: 5) }) {
            self.result = result
        }

        var client: PingService {
            PingService(ping: { host, _ in
                self.hosts.withValue { $0.append(host) }
                return self.result(host)
            })
        }
    }

    /// A ping that never answers until its effect is cancelled (Stop while pinging): it sleeps on a clock that
    /// never moves.
    static let pingUntilCancelled = PingService(ping: { _, configuration in
        try? await TestClock().sleep(for: .seconds(1))
        return .noReply(sent: configuration.count)
    })

    /// One measurement per `measure` call, in order, and a record of each call.
    final class Meter: Sendable {
        enum Measurement: Sendable {
            /// Yields the samples, then finishes, or fails with `error`.
            case samples([ThroughputSample], then: SpeedTestError? = nil)
            /// Yields the samples, then waits until the effect is cancelled (Stop).
            case samplesThenWait([ThroughputSample])
            /// Yields the samples, then the server's streams, then finishes.
            case samplesThenStreams([ThroughputSample], [StreamStat])
        }

        struct Start: Equatable {
            let host: String
            let port: UInt16
            let direction: TransferDirection
        }

        let starts = LockIsolated<[Start]>([])
        /// The options each start measured with.
        let options = LockIsolated<[TestOptions]>([])
        private let measurements: LockIsolated<[Measurement]>
        /// Keeps the waiting streams open until their consumer goes away.
        private let open = LockIsolated<[AsyncThrowingStream<MeterEvent, any Error>.Continuation]>([])

        init(_ measurements: [Measurement]) {
            self.measurements = LockIsolated(measurements)
        }

        var client: TransferMeter {
            TransferMeter(measure: { host, port, direction, options in
                self.options.withValue { $0.append(options) }
                self.starts.withValue {
                    $0.append(Start(host: host, port: port, direction: direction))
                }
                let measurement = self.measurements.withValue { $0.isEmpty ? .samples([]) : $0.removeFirst() }
                let (stream, continuation) = AsyncThrowingStream.makeStream(
                    of: MeterEvent.self,
                    throwing: (any Error).self
                )
                switch measurement {
                case let .samples(samples, error):
                    samples.forEach { continuation.yield(.sample($0)) }
                    continuation.finish(throwing: error)

                case let .samplesThenWait(samples):
                    samples.forEach { continuation.yield(.sample($0)) }
                    self.open.withValue { $0.append(continuation) }

                case let .samplesThenStreams(samples, streams):
                    samples.forEach { continuation.yield(.sample($0)) }
                    continuation.yield(.streams(streams))
                    continuation.finish()
                }
                return stream
            })
        }
    }

    /// Short transfers: two download samples and one upload sample. 12.5 MB in 0.25 s is 400 Mbps.
    static let download1 = ThroughputSample(
        elapsed: .milliseconds(250), totalBytes: 12_500_000, currentMbps: 400, averageMbps: 400
    )
    static let download2 = ThroughputSample(
        elapsed: .milliseconds(500), totalBytes: 28_750_000, currentMbps: 520, averageMbps: 460
    )
    static let upload1 = ThroughputSample(
        elapsed: .milliseconds(250), totalBytes: 2_875_000, currentMbps: 92, averageMbps: 92
    )

    /// Records what the app asked of iCloud sync.
    final class Sync: Sendable {
        enum Call: Equatable {
            case start
            case stop
        }

        let calls = LockIsolated<[Call]>([])

        var client: CloudSync {
            CloudSync(
                start: { self.calls.withValue { $0.append(.start) } },
                stop: { self.calls.withValue { $0.append(.stop) } }
            )
        }
    }
}
