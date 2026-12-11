//
//  ServerCatalogLive.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 01.12.2026.
//

import Foundation

public extension ServerCatalog {
    /// The list on the demo server, next to its `/ip`. Changing it changes the servers without an app update.
    static let remoteURL: URL = {
        guard let url = URL(string: "https://iperf.silverden.cz/servers.json") else {
            preconditionFailure("The catalog URL is a constant")
        }
        return url
    }()

    /// The list built into the app, used whenever the remote one can't be read: the demo server, four ports, one
    /// test per port at a time.
    static let bundled: [Server] = [
        Server(name: "Silverden demo", host: "iperf.silverden.cz", ports: 5201 ... 5204, source: .hosted)
    ]

    /// The remote list, read with an ephemeral session and no cache, so a changed list takes effect at once. Any
    /// failure (offline, a timeout, a non-2xx answer, a list with no usable server) means the bundled list. `timeout`
    /// is the request's `timeoutInterval`: it's short, because the bundled list is always there to fall back on.
    static func live(
        session: URLSession = .ephemeralNoCache,
        url: URL = ServerCatalog.remoteURL,
        timeout: Duration
    ) -> ServerCatalog {
        ServerCatalog(servers: {
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
            request.timeoutInterval = timeout.inSeconds
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            guard let (data, response) = try? await session.data(for: request),
                  let status = (response as? HTTPURLResponse)?.statusCode, (200 ..< 300).contains(status),
                  let servers = try? CatalogDTO.servers(from: data), !servers.isEmpty
            else {
                return bundled
            }

            return servers
        })
    }
}

public extension URLSession {
    /// No cache and no cookies, so nothing a request returns is kept on disk.
    static let ephemeralNoCache: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }()
}
