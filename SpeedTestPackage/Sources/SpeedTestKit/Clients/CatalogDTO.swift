//
//  CatalogDTO.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 01.12.2026.
//

import Foundation

/// The catalog file:
///
///     {"servers": [{"name": "Silverden demo", "host": "iperf.silverden.cz", "ports": [5201, 5210]}]}
///
/// `ports` is the first and the last port of the range; one port is `[5201, 5201]`. Fields the app doesn't know are
/// ignored, so the file can grow without breaking older versions.
struct CatalogDTO: Decodable, Sendable {
    struct Entry: Decodable, Sendable {
        let name: String
        let host: String
        let ports: [Int]
    }

    let servers: [Lossy<Entry>]
}

extension CatalogDTO {
    /// The usable servers in the file's order. An entry that doesn't decode or can't be used (an empty name or host,
    /// ports that aren't a valid range) is skipped instead of failing the list, and so is a repeated one. Throws only
    /// when the file isn't a catalog at all.
    static func servers(from data: Data) throws -> [Server] {
        let catalog = try JSONDecoder().decode(CatalogDTO.self, from: data)
        var seen = Set<Server.ID>()
        return catalog.servers
            .compactMap { $0.value.flatMap(Server.init(entry:)) }
            .filter { seen.insert($0.id).inserted }
    }
}

extension Server {
    /// The hosted server an entry describes, or `nil` when it can't be used.
    init?(entry: CatalogDTO.Entry) {
        let name = entry.name.trimmingCharacters(in: .whitespaces)
        let host = entry.host.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !host.isEmpty, entry.ports.count == 2,
              let first = UInt16(exactly: entry.ports[0]), let last = UInt16(exactly: entry.ports[1]),
              first > 0, first <= last
        else {
            return nil
        }

        self.init(name: name, host: host, ports: first ... last, source: .hosted)
    }
}

/// Wraps one array element; a malformed one decodes as `nil` instead of throwing.
struct Lossy<Value: Decodable & Sendable>: Decodable, Sendable {
    let value: Value?

    init(from decoder: any Decoder) throws {
        value = try? Value(from: decoder)
    }
}
