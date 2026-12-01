//
//  Server+Fixture.swift
//  SpeedTestKitTests
//
//  Created by Premysl Vlcek on 01.10.2026.
//

@testable import SpeedTestKit

extension Server {
    /// A hosted server named `name`, on `<host or name>.example.invalid`, ports 5201–5210 unless told otherwise.
    /// Tests assert on order by reading `server.name`.
    static func fixture(_ name: String, host: String? = nil, ports: ClosedRange<UInt16> = 5201 ... 5210) -> Server {
        Server(name: name, host: "\(host ?? name).example.invalid", ports: ports, source: .hosted)
    }
}
