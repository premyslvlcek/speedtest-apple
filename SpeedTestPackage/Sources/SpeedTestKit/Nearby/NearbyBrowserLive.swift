//
//  NearbyBrowserLive.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 11.12.2026.
//

import ConcurrencyExtras
import dnssd
import Foundation
import Network

public extension NearbyBrowser {
    /// Browses for `ServeService.bonjourType` with `NWBrowser` and resolves each device to its host name and port
    /// (`BonjourResolver`), without connecting to it.
    static var live: NearbyBrowser {
        NearbyBrowser(browse: {
            let (stream, continuation) = AsyncThrowingStream.makeStream(
                of: [NearbyServer].self,
                throwing: (any Error).self
            )
            let browser = NWBrowser(for: .bonjour(type: ServeService.bonjourType, domain: nil), using: .tcp)
            let found = FoundDevices(continuation: continuation)
            browser.stateUpdateHandler = { state in
                switch state {
                case let .failed(error), let .waiting(error):
                    if case .dns(Int32(kDNSServiceErr_PolicyDenied)) = error {
                        continuation.finish(throwing: NearbyError.localNetworkDenied)
                    } else if case .failed = state {
                        continuation.finish(throwing: error)
                    }

                default:
                    break
                }
            }
            browser.browseResultsChangedHandler = { results, _ in
                found.update(services: results.compactMap(Service.init))
            }
            continuation.onTermination = { _ in
                browser.cancel()
                found.cancel()
            }
            browser.start(queue: DispatchQueue(label: "cz.silverden.lopecast.nearby"))
            return stream
        })
    }
}

/// One advertised device, as the browser reports it. A device on several interfaces is reported once per
/// interface; the name is the same, so it's kept once.
private struct Service: Hashable, Sendable {
    var name: String
    var type: String
    var domain: String

    init?(_ result: NWBrowser.Result) {
        guard case let .service(name, type, domain, _) = result.endpoint else {
            return nil
        }

        self.name = name
        self.type = type
        self.domain = domain
    }
}

/// The resolved devices and the resolutions in flight. A device that goes away is dropped, its resolution with it;
/// one that doesn't resolve is left out.
private final class FoundDevices: Sendable {
    private struct Devices {
        var resolved: [String: NearbyServer] = [:]
        var resolving: [String: Task<Void, Never>] = [:]
    }

    private static let resolveTimeout = Duration.seconds(5)

    private let continuation: AsyncThrowingStream<[NearbyServer], any Error>.Continuation
    private let devices = LockIsolated(Devices())

    init(continuation: AsyncThrowingStream<[NearbyServer], any Error>.Continuation) {
        self.continuation = continuation
    }

    func update(services: [Service]) {
        let byName = Dictionary(services.map { ($0.name, $0) }) { first, _ in first }
        // Started under the lock, so a resolution that ends at once still finds itself registered.
        devices.withValue { devices in
            for name in Set(devices.resolved.keys).union(devices.resolving.keys) where byName[name] == nil {
                devices.resolved[name] = nil
                devices.resolving.removeValue(forKey: name)?.cancel()
            }
            let known = Set(devices.resolved.keys).union(devices.resolving.keys)
            for service in byName.values where !known.contains(service.name) {
                devices.resolving[service.name] = Task { await self.resolve(service) }
            }
        }
        publish()
    }

    func cancel() {
        devices.withValue { devices in
            devices.resolving.values.forEach { $0.cancel() }
            devices.resolving = [:]
        }
    }

    private func resolve(_ service: Service) async {
        guard let (host, port) = try? await BonjourResolver.resolve(
            name: service.name,
            type: service.type,
            domain: service.domain,
            timeout: Self.resolveTimeout
        ) else {
            return
        }

        let isCurrent = devices.withValue { devices in
            guard devices.resolving.removeValue(forKey: service.name) != nil else {
                return false
            }

            devices.resolved[service.name] = NearbyServer(name: service.name, host: host, port: port)
            return true
        }
        if isCurrent {
            publish()
        }
    }

    private func publish() {
        let servers = devices.value.resolved.values.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        continuation.yield(servers)
    }
}
