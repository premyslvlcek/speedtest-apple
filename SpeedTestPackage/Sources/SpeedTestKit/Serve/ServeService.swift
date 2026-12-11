//
//  ServeService.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 11.12.2026.
//

import Dependencies
import DependenciesMacros

/// This device as an iperf3 server: `iperf3 -c <address>` and other Lopecast devices test against it.
@DependencyClient
public struct ServeService: Sendable {
    /// Listens on `port` and advertises it to nearby devices, then reports each client's test. Fails only with a
    /// `ServeError`, at the start or when the listener stops; a failed test is an event, and serving goes on. Ending
    /// the iteration stops serving and ends a running test (the client is told).
    public var serve: @Sendable (_ port: UInt16) -> AsyncThrowingStream<ServeEvent, any Error> = { _ in
        AsyncThrowingStream { $0.finish() }
    }

    /// The addresses to show for this device: Wi-Fi, Ethernet and hotspot ones, IPv4 first.
    public var localAddresses: @Sendable () -> [String] = { [] }
}

public extension DependencyValues {
    @DependencyEntry(liveValue: ServeService.live)
    var serveService = ServeService()
}
