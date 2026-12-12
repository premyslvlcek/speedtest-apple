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
///
/// And on 2026-12-11, for the server side:
///
/// - `bidir-parameters`: `iperf3 -c 127.0.0.1 -t 1 -P 2 --bidir`
/// - `udp-parameters`: `iperf3 -c 127.0.0.1 -u -t 1`
/// - `bytes-parameters`: `iperf3 -c 127.0.0.1 -n 1M`
/// - `options-parameters`: `iperf3 -c 127.0.0.1 -t 1 --get-server-output -O 1 -b 100M -w 256K`
/// - `over-cap-reply.bin`: every byte the server sent for `iperf3 -c 127.0.0.1 -t 10` to
///   `iperf3 -s --server-max-duration 5`
///
/// And on 2026-12-12, through a proxy that also relayed UDP:
///
/// - `udp-upload-*`: `iperf3 -c 127.0.0.1 -u -t 1 -l 1400`; `udp-datagram.bin` is its first data datagram
/// - `udp-reverse-*`: `iperf3 -c 127.0.0.1 -u -t 1 -l 1400 -R`
/// - `udp-server-output-*`: `iperf3 -c 127.0.0.1 -u -t 2 -l 1400 --get-server-output` to a server without `-J`
enum Fixture {
    static func data(_ name: String, extension: String = "json") throws -> Data {
        let url = try #require(
            Bundle.module.url(forResource: name, withExtension: `extension`, subdirectory: "Fixtures")
        )
        return try Data(contentsOf: url)
    }

    /// The fixture as a JSON object, to compare by content rather than by key order and number formatting.
    static func object(_ name: String) throws -> NSDictionary {
        try #require(try JSONSerialization.jsonObject(with: data(name)) as? NSDictionary)
    }
}
