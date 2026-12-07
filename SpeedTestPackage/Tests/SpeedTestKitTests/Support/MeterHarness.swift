//
//  MeterHarness.swift
//  SpeedTestKitTests
//
//  Created by Premysl Vlcek on 01.10.2026.
//

import Clocks
import Dependencies
import SpeedTestKit

/// The live `TransferMeter` on fakes. With the defaults every transfer starts at once and runs to the end.
func makeMeter(
    transfer: TransferService = FakeTransferService().service,
    network: NetworkMonitor = FakeNetworkMonitor().monitor,
    clock: any Clock<Duration> = ImmediateClock()
) -> TransferMeter {
    withDependencies {
        $0.transferService = transfer
        $0.networkMonitor = network
        $0.continuousClock = clock
    } operation: {
        TransferMeter.live
    }
}

enum MeterFixtures {
    static let host = "vinohrady.example.invalid"
    static let port: UInt16 = 5203
}

/// Everything one measurement produced.
struct Measurement {
    var samples: [ThroughputSample] = []
    /// The per-stream results, in the order they came; one entry per `.streams` event.
    var streamReports: [[StreamStat]] = []
    /// How many samples had arrived when the streams did.
    var samplesBeforeStreams: Int?
    var error: (any Error)?

    var speedTestError: SpeedTestError? {
        error as? SpeedTestError
    }
}

extension AsyncThrowingStream where Element == MeterEvent, Failure == any Error {
    /// Reads the stream to its end, in the calling task.
    func collect() async -> Measurement {
        var measurement = Measurement()
        do {
            for try await event in self {
                switch event {
                case let .sample(sample):
                    measurement.samples.append(sample)

                case let .streams(streams):
                    // Samples after the streams would break the contract: record the order to catch it.
                    measurement.streamReports.append(streams)
                    measurement.samplesBeforeStreams = measurement.samples.count
                }
            }
        } catch {
            measurement.error = error
        }
        return measurement
    }
}
