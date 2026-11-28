//
//  Fixture.swift
//  IPerf3Tests
//
//  Created by Premysl Vlcek on 28.11.2026.
//

import Foundation
import Testing

/// Bodies of the JSON frames on a real control connection, captured on macOS (2026-11-28) between iperf 3.22.1's
/// own client and server through a logging proxy on 127.0.0.1:
///
/// - `reverse-*`: `iperf3 -c 127.0.0.1 -t 1 -P 3 -R` (download)
/// - `upload-parameters`: `iperf3 -c 127.0.0.1 -t 1 -P 3`
enum Fixture {
    static func data(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    /// The fixture as a JSON object, to compare by content rather than by key order and number formatting.
    static func object(_ name: String) throws -> NSDictionary {
        try #require(try JSONSerialization.jsonObject(with: data(name)) as? NSDictionary)
    }
}
