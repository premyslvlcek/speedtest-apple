//
//  ClientIPLookup.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 01.12.2026.
//

import Dependencies
import DependenciesMacros
import Foundation

/// The device's public address and its provider, shown next to the result.
@DependencyClient
public struct ClientIPLookup: Sendable {
    public var lookUp: @Sendable () async throws -> ClientIP
}

public extension DependencyValues {
    @DependencyEntry(
        liveValue: ClientIPLookup.live(timeout: SpeedTestConfiguration.standard.catalogTimeout),
        previewValue: ClientIPLookup.scripted
    )
    var clientIPLookup = ClientIPLookup()
}

public extension ClientIPLookup {
    /// Our demo server's address lookup, `GET /ip`, which answers `{"ip":"…"}` with the address it sees.
    static let endpoint: URL = {
        guard let url = URL(string: "https://iperf.silverden.cz/ip") else {
            preconditionFailure("The lookup URL is a constant")
        }
        return url
    }()

    /// Over HTTPS with an ephemeral session, so the address isn't kept on disk. Throws on any failure, including a
    /// non-2xx answer or a body it can't read.
    static func live(
        session: URLSession = .ephemeralNoCache,
        url: URL = ClientIPLookup.endpoint,
        timeout: Duration
    ) -> ClientIPLookup {
        ClientIPLookup(lookUp: {
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
            request.timeoutInterval = timeout.inSeconds
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await session.data(for: request)
            guard let status = (response as? HTTPURLResponse)?.statusCode, (200 ..< 300).contains(status) else {
                throw URLError(.badServerResponse)
            }

            return try ClientIP(dto: JSONDecoder().decode(ClientIPDTO.self, from: data))
        })
    }
}
