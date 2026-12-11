//
//  NearbyBrowser.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 11.12.2026.
//

import Dependencies
import DependenciesMacros

/// Finding the other devices with Lopecast in Serve mode on the local network.
@DependencyClient
public struct NearbyBrowser: Sendable {
    /// The devices found so far, sorted by name, as a whole list again at every change, until the iteration ends.
    /// The first browse asks for the local network; without it the stream fails with
    /// `NearbyError.localNetworkDenied`.
    public var browse: @Sendable () -> AsyncThrowingStream<[NearbyServer], any Error> = {
        AsyncThrowingStream { $0.finish() }
    }
}

public enum NearbyError: Error, Equatable {
    /// The user didn't allow the local network (Settings › Privacy & Security › Local Network).
    case localNetworkDenied
}

public extension DependencyValues {
    @DependencyEntry(liveValue: NearbyBrowser.live)
    var nearbyBrowser = NearbyBrowser()
}
