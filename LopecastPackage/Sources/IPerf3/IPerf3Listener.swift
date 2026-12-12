//
//  IPerf3Listener.swift
//  IPerf3
//
//  Created by Premysl Vlcek on 11.12.2026.
//

import Foundation
import Network
import os

/// An iperf3 server's port: it takes one test at a time, as iperf3's own server does.
///
/// Every connection starts with a cookie, which the listener reads first. With no test going, the connection becomes
/// the control connection of a new `ServerSession`, delivered through `events`; the caller runs it. A connection with
/// the running test's cookie, while the test waits for its data connections, becomes one of them. Anything else is
/// refused with `accessDenied`, the byte iperf3's client reports as "the server is busy". Unlike iperf3, the port
/// stays open between tests.
///
/// The same port takes UDP: a UDP test's streams are flows that start with iperf3's handshake (`UDPHandshake`), with
/// no cookie, handed to the running test while it waits for them, as iperf3's server does. Anything else sent to the
/// UDP port is dropped. If the UDP port can't be opened, TCP tests still run.
public final class IPerf3Listener: Sendable {
    public enum Event: Sendable {
        /// A client started a test: run the session.
        case test(ServerSession)
        /// A second client was turned away while a test was going.
        case refusedBusy(peer: String)
    }

    private struct State: Sendable {
        var active: ServerSession?
        /// Connections whose cookie hasn't been read yet, closed by `stop()`.
        var pending: [ObjectIdentifier: Connection] = [:]
    }

    public let events: AsyncStream<Event>
    private let continuation: AsyncStream<Event>.Continuation
    private let listener: NWListener
    /// Opened on the TCP listener's port once that is known.
    private let udpListener = OSAllocatedUnfairLock<NWListener?>(initialState: nil)
    private let loopbackOnly: Bool
    private let limits: ServerLimits
    private let clock: any Clock<Duration>
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// A listener on `port` (0 for any free port) of every interface, or of 127.0.0.1 only with `loopbackOnly`.
    /// With `bonjourType` (`_lopecast._tcp`) it's advertised under the device's name while it listens. Not started
    /// yet: `start()` starts it.
    public init(
        port: UInt16,
        limits: ServerLimits = ServerLimits(),
        loopbackOnly: Bool = false,
        bonjourType: String? = nil,
        clock: any Clock<Duration> = ContinuousClock()
    ) throws {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.allowLocalEndpointReuse = true
        let endpointPort = NWEndpoint.Port(rawValue: port) ?? .any
        if loopbackOnly {
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: endpointPort)
            listener = try NWListener(using: parameters)
        } else {
            listener = try NWListener(using: parameters, on: endpointPort)
        }
        if let bonjourType {
            listener.service = NWListener.Service(type: bonjourType)
        }
        self.limits = limits
        self.loopbackOnly = loopbackOnly
        self.clock = clock
        (events, continuation) = AsyncStream.makeStream(of: Event.self)
    }

    /// Starts listening and returns the port, once the listener is ready. Throws the listener's error, such as the
    /// port being in use. A listener that fails later (the network went away, the app was suspended) finishes
    /// `events`.
    public func start() async throws -> UInt16 {
        listener.newConnectionHandler = { [weak self] connection in
            self?.admit(Connection(connection))
        }
        let port = try await startTCP()
        startUDP(on: port)
        return port
    }

    private func startTCP() async throws -> UInt16 {
        let resumed = OSAllocatedUnfairLock(initialState: false)
        return try await withCheckedThrowingContinuation { (ready: CheckedContinuation<UInt16, any Error>) in
            listener.stateUpdateHandler = { [listener, continuation] state in
                let result: Result<UInt16, any Error>? = switch state {
                case .ready:
                    .success(listener.port?.rawValue ?? 0)

                case let .failed(error), let .waiting(error):
                    .failure(error)

                case .cancelled:
                    .failure(CancellationError())

                case .setup:
                    nil

                @unknown default:
                    nil
                }
                guard let result else {
                    return
                }
                let isFirst = resumed.withLock { resumed in
                    defer { resumed = true }
                    return !resumed
                }
                if isFirst {
                    ready.resume(with: result)
                } else if case .failure = result {
                    continuation.finish()
                }
            }
            listener.start(queue: DispatchQueue(label: "IPerf3.Listener"))
        }
    }

    /// Stops listening, ends the running test (the client is told) and finishes `events`.
    public func stop() {
        let (active, pending) = state.withLock { state in
            defer {
                state.active = nil
                state.pending = [:]
            }
            return (state.active, Array(state.pending.values))
        }
        listener.cancel()
        udpListener.withLock { $0?.cancel() }
        active?.cancel()
        pending.forEach { $0.cancel() }
        continuation.finish()
    }

    /// Reads the cookie of a new connection, then decides what it is.
    private func admit(_ connection: Connection) {
        let key = ObjectIdentifier(connection.connection)
        state.withLock { $0.pending[key] = connection }
        Task {
            let cookie: Data
            do {
                try await connection.open()
                cookie = try await connection.receive(exactly: Cookie.length)
            } catch {
                connection.cancel()
                state.withLock { _ = $0.pending.removeValue(forKey: key) }
                return
            }

            let event: Event? = state.withLock { state in
                guard state.pending.removeValue(forKey: key) != nil else {
                    // `stop()` closed it meanwhile.
                    return nil
                }

                if let active = state.active, active.isActive {
                    return active.attach(connection, cookie: cookie)
                        ? nil
                        : .refusedBusy(peer: connection.connection.endpoint.hostDescription)
                }
                let session = ServerSession(control: connection, cookie: cookie, limits: limits, clock: clock)
                state.active = session
                return .test(session)
            }
            if case .refusedBusy = event {
                await refuse(connection)
            }
            if let event {
                continuation.yield(event)
            }
        }
    }

    /// Opens the UDP side of `port`. Not ready yet when `start()` returns, which a client can't notice: a UDP test
    /// starts with a TCP conversation first.
    private func startUDP(on port: UInt16) {
        let parameters = NWParameters.udp
        parameters.allowLocalEndpointReuse = true
        guard let endpointPort = NWEndpoint.Port(rawValue: port) else {
            return
        }

        let udp: NWListener
        do {
            if loopbackOnly {
                parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: endpointPort)
                udp = try NWListener(using: parameters)
            } else {
                udp = try NWListener(using: parameters, on: endpointPort)
            }
        } catch {
            return
        }
        udp.newConnectionHandler = { [weak self] flow in
            self?.admitUDP(Connection(flow))
        }
        udpListener.withLock { $0 = udp }
        udp.start(queue: DispatchQueue(label: "IPerf3.UDPListener"))
    }

    /// Reads a UDP flow's first datagram: iperf3's handshake gives it to the running test, if that is waiting for
    /// one. Anything else is dropped.
    private func admitUDP(_ flow: Connection) {
        let key = ObjectIdentifier(flow.connection)
        state.withLock { $0.pending[key] = flow }
        Task {
            let first: Data?
            do {
                try await flow.open()
                first = try await flow.receiveDatagram()
            } catch {
                first = nil
            }
            let accepted = state.withLock { state in
                guard state.pending.removeValue(forKey: key) != nil, first == UDPHandshake.connect,
                      let active = state.active, active.isActive
                else {
                    return false
                }

                return active.attach(flow, cookie: nil)
            }
            if !accepted {
                flow.cancel()
            }
        }
    }

    /// Sends `accessDenied` and closes, as iperf3's server does to a second client.
    private func refuse(_ connection: Connection) async {
        try? await connection.send(Data([ProtocolState.accessDenied.byte]))
        connection.cancel()
    }
}
