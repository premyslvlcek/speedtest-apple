//
//  ClientIPDTO.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 02.10.2026.
//

/// The answer of the address lookup, `GET /ip`: the address, and the provider when the server knows it (ours doesn't
/// yet, so the line shows the address alone).
struct ClientIPDTO: Decodable, Sendable {
    let ip: String
    let isp: String?
}

extension ClientIP {
    /// The address an answer carries. An empty provider counts as unknown.
    init(dto: ClientIPDTO) {
        let provider = dto.isp.flatMap { $0.isEmpty ? nil : $0 }
        self.init(address: dto.ip, provider: provider)
    }
}
