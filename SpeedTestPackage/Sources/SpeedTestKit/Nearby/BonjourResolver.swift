//
//  BonjourResolver.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 11.12.2026.
//

import ConcurrencyExtras
import dnssd
import Foundation

/// A Bonjour service's host name and port, from DNS-SD, without connecting to it: Network.framework resolves a
/// service only by opening a connection, which here would be an iperf3 connection that never sends its cookie.
enum BonjourResolver {
    struct ResolveFailed: Error {}

    /// The host name without its trailing dot (`Name.local`) and the port, or `ResolveFailed` when the service
    /// doesn't answer within `timeout`.
    static func resolve(
        name: String,
        type: String,
        domain: String,
        timeout: Duration
    ) async throws -> (host: String, port: UInt16) {
        let request = ResolveRequest()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                request.start(name: name, type: type, domain: domain, timeout: timeout, continuation: continuation)
            }
        } onCancel: {
            request.finish(.failure(CancellationError()))
        }
    }
}

/// One resolution. Everything that touches the DNS-SD reference runs on `queue`, the one its replies arrive on, so
/// the reference is released exactly once and no reply arrives after it.
private final class ResolveRequest: Sendable {
    typealias Reply = Result<(host: String, port: UInt16), any Error>

    private struct Progress {
        var continuation: CheckedContinuation<(host: String, port: UInt16), any Error>?
        /// The `DNSServiceRef`, as its bit pattern: a pointer isn't `Sendable`.
        var reference: Int?
        var isFinished = false
    }

    private let queue = DispatchQueue(label: "cz.silverden.lopecast.resolve")
    private let progress = LockIsolated(Progress())

    func start(
        name: String,
        type: String,
        domain: String,
        timeout: Duration,
        continuation: CheckedContinuation<(host: String, port: UInt16), any Error>
    ) {
        queue.async { [self] in
            let isFinished = progress.withValue { progress in
                progress.continuation = continuation
                return progress.isFinished
            }
            guard !isFinished else {
                // Cancelled before it started.
                continuation.resume(throwing: CancellationError())
                return
            }

            var reference: DNSServiceRef?
            // Retained for the replies; released with the reference.
            let context = Unmanaged.passRetained(self).toOpaque()
            let error = DNSServiceResolve(
                &reference,
                0,
                UInt32(kDNSServiceInterfaceIndexAny),
                name,
                type,
                domain,
                { _, _, _, error, _, hostTarget, port, _, _, context in
                    // DNS-SD's reply, on `queue`.
                    guard let context else {
                        return
                    }

                    Unmanaged<ResolveRequest>.fromOpaque(context).takeUnretainedValue()
                        .finishOnQueue(ResolveRequest.reply(error: error, hostTarget: hostTarget, port: port))
                },
                context
            )
            guard error == kDNSServiceErr_NoError, let reference else {
                Unmanaged<ResolveRequest>.fromOpaque(context).release()
                finishOnQueue(.failure(BonjourResolver.ResolveFailed()))
                return
            }

            DNSServiceSetDispatchQueue(reference, queue)
            let pattern = Int(bitPattern: reference)
            progress.withValue { $0.reference = pattern }
            queue.asyncAfter(deadline: .now() + timeout.timeInterval) { [self] in
                finishOnQueue(.failure(BonjourResolver.ResolveFailed()))
            }
        }
    }

    func finish(_ reply: Reply) {
        queue.async { [self] in
            finishOnQueue(reply)
        }
    }

    /// A reply's host without its trailing dot (`Name.local`), and its port, which DNS-SD gives in network order.
    static func reply(error: DNSServiceErrorType, hostTarget: UnsafePointer<CChar>?, port: UInt16) -> Reply {
        guard error == kDNSServiceErr_NoError, let hostTarget else {
            return .failure(BonjourResolver.ResolveFailed())
        }

        var host = String(cString: hostTarget)
        if host.hasSuffix(".") {
            host.removeLast()
        }
        return .success((host: host, port: UInt16(bigEndian: port)))
    }

    /// Runs on `queue`: from `finish`, the timeout, or a reply.
    func finishOnQueue(_ reply: Reply) {
        let taken = progress.withValue { progress -> Progress? in
            guard !progress.isFinished else {
                return nil
            }

            progress.isFinished = true
            let taken = progress
            progress.continuation = nil
            progress.reference = nil
            return taken
        }
        guard let taken else {
            return
        }

        if let pattern = taken.reference, let reference = DNSServiceRef(bitPattern: pattern) {
            DNSServiceRefDeallocate(reference)
            Unmanaged.passUnretained(self).release()
        }
        taken.continuation?.resume(with: reply)
    }
}

private extension Duration {
    var timeInterval: TimeInterval {
        let (seconds, attoseconds) = components
        return TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18
    }
}
