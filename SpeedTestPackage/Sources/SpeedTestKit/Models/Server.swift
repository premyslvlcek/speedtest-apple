//
//  Server.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 01.10.2026.
//

/// One iperf3 server: a host and the ports it listens on. iperf3 runs one test at a time per port, so a host that
/// serves many clients runs a process on each port of a range.
public struct Server: Sendable, Hashable, Identifiable {
    /// Where the server came from.
    public enum Source: Sendable, Hashable {
        /// Ours, from the catalog.
        case hosted
        /// One the user added.
        case saved
        /// Another device with Lopecast in Serve mode, found on the local network.
        case nearby
    }

    /// What the app shows, as the catalog or the user wrote it.
    public let name: String
    public let host: String
    /// The ports to try, in order: a busy one moves on to the next.
    public let ports: ClosedRange<UInt16>
    public let source: Source

    public init(name: String, host: String, ports: ClosedRange<UInt16>, source: Source) {
        self.name = name
        self.host = host
        self.ports = ports
        self.source = source
    }

    /// "host:5201", or "host:5201–5210" for a range; an IPv6 address in brackets.
    public var address: String {
        let host = host.contains(":") ? "[\(host)]" : host
        let ports = ports.count == 1 ? "\(ports.lowerBound)" : "\(ports.lowerBound)–\(ports.upperBound)"
        return "\(host):\(ports)"
    }

    /// The host and its port range: one entry per host and range, even if two share a name.
    public var id: String {
        "\(host):\(ports.lowerBound)-\(ports.upperBound)"
    }
}
