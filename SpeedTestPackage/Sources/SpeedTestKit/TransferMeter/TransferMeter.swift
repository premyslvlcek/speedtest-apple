//
//  TransferMeter.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 01.10.2026.
//

import Dependencies
import DependenciesMacros

/// Measures one transfer: waits for the first byte (t0), then samples it every `sampleInterval` until
/// t0 + the direction's duration in the run's `TestOptions`. An upload sends no samples during its first second (its warm-up).
@DependencyClient
public struct TransferMeter: Sendable {
    /// A sample every `sampleInterval` from t0 (for upload, from the end of its warm-up); the last one at exactly
    /// t0 + the duration, then the server's per-stream results, then the stream finishes.
    /// It fails only with a `SpeedTestError`. Ending the iteration (Stop) cancels the transfer.
    public var measure: @Sendable (
        _ host: String,
        _ port: UInt16,
        _ direction: TransferDirection,
        _ options: TestOptions
    ) -> AsyncThrowingStream<MeterEvent, any Error> = { _, _, _, _ in AsyncThrowingStream { $0.finish() } }
}

public extension DependencyValues {
    @DependencyEntry(liveValue: TransferMeter.live, previewValue: TransferMeter.scripted)
    var transferMeter = TransferMeter()
}
