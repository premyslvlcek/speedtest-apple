//
//  UDPMeter.swift
//  LopecastKit
//
//  Created by Premysl Vlcek on 12.12.2026.
//

import Dependencies
import DependenciesMacros

@DependencyClient
public struct UDPMeter: Sendable {
    /// One UDP direction at `mbps` for `SpeedTestConfiguration.udpDuration`: a download's loss every 0.5 s, then the
    /// result, then the stream finishes. It fails only with a `UDPFailure`. Ending the iteration (Stop) cancels it.
    public var measure: @Sendable (
        _ host: String,
        _ port: UInt16,
        _ direction: TransferDirection,
        _ mbps: Int
    ) -> AsyncThrowingStream<UDPMeterEvent, any Error> = { _, _, _, _ in AsyncThrowingStream { $0.finish() } }
}

public extension DependencyValues {
    @DependencyEntry(liveValue: UDPMeter.live, previewValue: UDPMeter.scripted)
    var udpMeter = UDPMeter()
}
