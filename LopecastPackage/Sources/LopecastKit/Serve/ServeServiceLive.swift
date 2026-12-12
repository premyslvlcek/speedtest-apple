//
//  ServeServiceLive.swift
//  LopecastKit
//
//  Created by Premysl Vlcek on 11.12.2026.
//

import Dependencies
import Foundation
import IPerf3
import Network

public extension ServeService {
    /// The Bonjour type Lopecast servers are advertised under. Listed in the app's `NSBonjourServices`.
    static let bonjourType = "_lopecast._tcp"

    /// Serving on `IPerf3Listener` and the registered `continuousClock`, resolved when this value is created.
    static var live: ServeService {
        @Dependency(\.continuousClock) var clock

        let measurement = ServeMeasurement(clock: clock, configuration: .standard)
        return ServeService(
            serve: { port in
                let (stream, continuation) = AsyncThrowingStream.makeStream(
                    of: ServeEvent.self,
                    throwing: (any Error).self
                )
                let serving = Task {
                    do {
                        try await serve(on: port, measurement: measurement) { continuation.yield($0) }
                    } catch {
                        continuation.finish(throwing: Task.isCancelled ? nil : error)
                    }
                }
                continuation.onTermination = { _ in
                    serving.cancel()
                }
                return stream
            },
            localAddresses: {
                LocalAddresses.shown(LocalAddresses.current())
            }
        )
    }
}

private extension ServeService {
    /// Listens until cancelled or until the listener stops, serving one test at a time; each test runs in its own
    /// child task, so a second client is refused while one runs.
    static func serve(
        on port: UInt16,
        measurement: ServeMeasurement,
        onEvent: @escaping @Sendable (ServeEvent) -> Void
    ) async throws {
        let listener = try IPerf3Listener(port: port, bonjourType: bonjourType)
        defer { listener.stop() }
        do {
            try await onEvent(.listening(port: listener.start()))
        } catch {
            throw mapping(error, port: port)
        }

        await withTaskGroup(of: Void.self) { group in
            for await event in listener.events {
                switch event {
                case let .test(session):
                    group.addTask {
                        await measurement.serve(ServedSession(session), onEvent: onEvent)
                    }

                case let .refusedBusy(peer):
                    onEvent(.refusedBusy(peer: peer))
                }
            }
            group.cancelAll()
        }
        try Task.checkCancellation()
        throw ServeError.stopped
    }

    /// The listener's start error as a `ServeError`.
    static func mapping(_ error: any Error, port: UInt16) -> ServeError {
        switch error as? NWError {
        case .posix(.EADDRINUSE):
            .portInUse(port)

        case .dns(Int32(kDNSServiceErr_PolicyDenied)):
            .localNetworkDenied

        default:
            .stopped
        }
    }
}

private extension ServedSession {
    init(_ session: ServerSession) {
        self.init(
            peer: session.peer,
            run: {
                try await session.run().udp.map { totals in
                    UDPResult(jitterMilliseconds: totals.jitter * 1000, lost: totals.lost, packets: totals.packets)
                }
            },
            waitForFirstByte: { try await session.waitForFirstByte() },
            info: {
                session.request.map { request in
                    let directions: [ServedDirection] = switch request.direction {
                    case .clientSends: [.received]
                    case .serverSends: [.sent]
                    case .both: [.received, .sent]
                    }
                    return ServedTestInfo(
                        peer: session.peer,
                        directions: directions,
                        streams: request.parallelStreams,
                        duration: .seconds(request.durationSeconds)
                    )
                }
            },
            bytes: { direction in
                direction == .received ? session.receivedBytes : session.sentBytes
            },
            cancel: { session.cancel() }
        )
    }
}
