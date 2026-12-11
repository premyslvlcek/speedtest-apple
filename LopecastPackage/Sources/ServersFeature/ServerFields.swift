//
//  ServerFields.swift
//  ServersFeature
//
//  Created by Premysl Vlcek on 02.12.2026.
//

import Foundation

/// The form's three fields as typed, and the rules that turn them into a server.
struct ServerFields: Equatable, Sendable {
    var name: String
    var host: String
    var port: String

    static let defaultPort = 5201

    /// Why the fields don't make a server yet. A missing host has no message: the empty field says it.
    enum Problem: Error, Equatable, Sendable {
        case hostMissing
        /// A URL, a path, spaces, or a port after the host.
        case hostInvalid
        case portInvalid
    }

    struct Valid: Equatable, Sendable {
        let name: String
        let host: String
        let port: Int
    }

    /// Trimmed. An empty name becomes the host. An IPv6 address may come in brackets; they're dropped, since the
    /// address shows them anyway.
    var validated: Result<Valid, Problem> {
        var host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if host.hasPrefix("["), host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        guard !host.isEmpty else {
            return .failure(.hostMissing)
        }

        // One colon is a host with a port ("nas.local:5201"); an IPv6 address has at least two.
        let colons = host.count { $0 == ":" }
        guard !host.contains(where: { $0.isWhitespace || $0 == "/" || $0 == "@" }), colons != 1 else {
            return .failure(.hostInvalid)
        }
        guard let port = Int(port.trimmingCharacters(in: .whitespacesAndNewlines)), (1 ... 65535).contains(port) else {
            return .failure(.portInvalid)
        }

        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return .success(Valid(name: name.isEmpty ? host : name, host: host, port: port))
    }
}
