//
//  ServerDirectoryIPerf3.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 01.12.2026.
//

import Foundation

public extension ServerDirectory {
    /// A directory of one iperf3 server, typed by hand, on iperf3's default port. There's no token: `token()`
    /// returns an empty one, which the iperf3 transfer doesn't read. The device's address still comes from the live
    /// directory.
    static func iperf3(host: String) -> ServerDirectory {
        let live = ServerDirectory.live(timeout: SpeedTestConfiguration.standard.directoryTimeout)
        let server = Server.iperf3(host: host, port: TransferConfiguration().iperf3Port)
        return ServerDirectory(
            fetch: { _ in [server] },
            token: { TransferToken(value: "") },
            clientIP: { try await live.clientIP() }
        )
    }
}

extension Server {
    /// An iperf3 server at `iperf3://<host>:<port>`, named after its host. It has no location: with location off the
    /// run doesn't need one, and the coordinate is a placeholder.
    static func iperf3(host: String, port: UInt16) -> Server {
        var components = URLComponents()
        components.scheme = "iperf3"
        // An IPv6 address goes in brackets in a URL; `host` keeps it bare for the connection.
        components.host = host.contains(":") ? "[\(host)]" : host
        components.port = Int(port)
        return Server(
            url: components.url ?? URL(filePath: "/"),
            host: host,
            coordinate: Coordinate(latitude: 0, longitude: 0),
            provider: "iperf3",
            city: host
        )
    }
}
