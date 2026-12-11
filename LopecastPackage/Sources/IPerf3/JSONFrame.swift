//
//  JSONFrame.swift
//  IPerf3
//
//  Created by Premysl Vlcek on 28.11.2026.
//

import Foundation

/// How iperf3 sends JSON on the control connection: a 4-byte big-endian length, then that many bytes of JSON,
/// with no terminator (`JSON_write` and `JSON_read` in esnet/iperf).
public enum JSONFrame {
    public static let headerLength = 4

    /// The longest body this client reads. Ours, not iperf3's: a server's results for 128 streams are about 30 KB,
    /// so a larger length means a broken or hostile server, and reading it would only use up memory.
    public static let maximumBodyLength = 1 << 20

    /// The header and the body, ready to write.
    public static func encode(_ body: Data) -> Data {
        let length = UInt32(body.count)
        var frame = Data([
            UInt8(truncatingIfNeeded: length >> 24),
            UInt8(truncatingIfNeeded: length >> 16),
            UInt8(truncatingIfNeeded: length >> 8),
            UInt8(truncatingIfNeeded: length)
        ])
        frame.append(body)
        return frame
    }

    /// The length of the body that follows `header`. Throws `malformedFrame` unless the header is exactly 4 bytes
    /// and the length isn't zero, and `frameTooLarge` above `maximumBodyLength`.
    public static func bodyLength(header: Data) throws -> Int {
        guard header.count == headerLength else {
            throw IPerf3Error.malformedFrame
        }

        let length = header.reduce(0) { $0 << 8 | Int($1) }
        guard length > 0 else {
            throw IPerf3Error.malformedFrame
        }
        guard length <= maximumBodyLength else {
            throw IPerf3Error.frameTooLarge(length)
        }

        return length
    }
}
