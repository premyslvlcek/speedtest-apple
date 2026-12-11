//
//  NearbyServer.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 11.12.2026.
//

/// Another device with Lopecast in Serve mode on the local network, found over Bonjour.
public struct NearbyServer: Sendable, Hashable, Identifiable {
    /// The device's Bonjour name; unique on the network, so it's also the id.
    public var name: String
    /// Its local host name, `Name.local`: a run pings it and connects to it like any host.
    public var host: String
    public var port: UInt16

    public init(name: String, host: String, port: UInt16) {
        self.name = name
        self.host = host
        self.port = port
    }

    public var id: String {
        name
    }
}

public extension Server {
    /// The server a run measures when the user picked this nearby device.
    init(nearby: NearbyServer) {
        self.init(name: nearby.name, host: nearby.host, ports: nearby.port ... nearby.port, source: .nearby)
    }
}
