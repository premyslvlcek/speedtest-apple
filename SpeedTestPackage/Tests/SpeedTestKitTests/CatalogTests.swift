//
//  CatalogTests.swift
//  SpeedTestKitTests
//
//  Created by Premysl Vlcek on 01.12.2026.
//

import ConcurrencyExtras
import Foundation
import Testing

@testable import SpeedTestKit

@Suite struct CatalogDTOTests {
    /// One file with every kind of entry: usable ones, extra fields, and each way an entry can be unusable.
    @Test func keepsTheUsableEntriesInTheFilesOrder() throws {
        let servers = try CatalogDTO.servers(from: Fixture.data("catalog"))

        #expect(servers == [
            Server(name: "Demo Frankfurt", host: "frankfurt.example.invalid", ports: 5201 ... 5210, source: .hosted),
            Server(name: "Single port", host: "single.example.invalid", ports: 5201 ... 5201, source: .hosted)
        ])
    }

    @Test func aFileThatIsNotACatalogThrows() {
        #expect(throws: DecodingError.self) {
            try CatalogDTO.servers(from: Data("[]".utf8))
        }
    }
}

@Suite struct ServerCatalogLiveTests {
    @Test func readsTheRemoteListWithTheTimeoutAndNoCache() async throws {
        let requests = RecordedRequests()
        let body = try Fixture.data("catalog")
        let (session, baseURL) = StubURLProtocol.make { request in
            requests.append(request)
            return .response(statusCode: 200, body: body)
        }
        let url = baseURL.appending(path: "servers.json")

        let servers = await ServerCatalog.live(session: session, url: url, timeout: .seconds(3)).servers()

        #expect(servers.map(\.name) == ["Demo Frankfurt", "Single port"])
        let request = try #require(requests.all.first)
        #expect(request.url == url)
        #expect(request.timeoutInterval == 3)
        #expect(request.cachePolicy == .reloadIgnoringLocalCacheData)
    }

    /// The built-in list is always there: a list that can't be read, or has no usable server, never ends a run.
    @Test(arguments: [
        StubOutcome.response(statusCode: 404, body: Data()),
        .failure(URLError(.notConnectedToInternet)),
        .response(statusCode: 200, body: Data("<html>".utf8)),
        .response(statusCode: 200, body: Data(#"{"servers": [{"name": "No host"}]}"#.utf8))
    ])
    func anythingElseFallsBackToTheBuiltInList(outcome: StubOutcome) async {
        let (session, baseURL) = StubURLProtocol.make { _ in outcome }

        let servers = await ServerCatalog.live(session: session, url: baseURL, timeout: .seconds(3)).servers()

        #expect(servers == ServerCatalog.bundled)
    }
}

@Suite struct ClientIPLookupLiveTests {
    /// Our server answers with the address alone; the provider is then unknown.
    @Test func readsTheAddress() async throws {
        let body = try Fixture.data("client-ip")
        let (session, baseURL) = StubURLProtocol.make { _ in .response(statusCode: 200, body: body) }

        let clientIP = try await ClientIPLookup.live(session: session, url: baseURL, timeout: .seconds(3)).lookUp()

        #expect(clientIP == ClientIP(address: "203.0.113.7", provider: nil))
    }

    @Test func anAnswerThatIsNotASuccessThrows() async {
        let (session, baseURL) = StubURLProtocol.make { _ in .response(statusCode: 503, body: Data()) }

        await #expect(throws: URLError.self) {
            try await ClientIPLookup.live(session: session, url: baseURL, timeout: .seconds(3)).lookUp()
        }
    }
}

/// The requests a stub answered, in order.
final class RecordedRequests: Sendable {
    private let requests = LockIsolated<[URLRequest]>([])

    var all: [URLRequest] {
        requests.value
    }

    func append(_ request: URLRequest) {
        requests.withValue { $0.append(request) }
    }
}
