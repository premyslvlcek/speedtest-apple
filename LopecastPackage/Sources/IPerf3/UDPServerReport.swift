//
//  UDPServerReport.swift
//  IPerf3
//
//  Created by Premysl Vlcek on 12.12.2026.
//

import Foundation

/// What one UDP stream had counted at a moment: the marks the server's report is made of.
struct UDPMark: Sendable, Equatable {
    var bytes: Int64 = 0
    /// The highest datagram number seen, or the datagrams sent.
    var packets = 0
    var lost = 0
    /// In seconds.
    var jitter = 0.0
}

/// A UDP stream's counts at every whole second of the test, for its report. `marks[i]` is what had been counted
/// when second `i + 1` began.
struct UDPSecondMarks: Sendable, Equatable {
    private(set) var marks: [UDPMark] = []

    /// Called before counting a datagram `elapsed` seconds into the test, with what was counted until then: every
    /// second that has passed since the last call gets that mark. A second without datagrams repeats it.
    mutating func pass(_ elapsed: Double, counted: UDPMark) {
        while Double(marks.count + 1) <= elapsed {
            marks.append(counted)
        }
    }
}

/// The server's report of a UDP test, as iperf3's server writes it without `-J`: a line per stream per second, then
/// the totals below a dashed line. Sent as `server_output_text` when the client asks (`--get-server-output`); iperf3's
/// client prints it, and this app's reads the seconds back (`UDPInterval.intervals(fromServerOutput:)`).
///
///     [  1]   0.00-1.00   sec   128 KBytes  1.05 Mbits/sec  0.018 ms  0/94 (0%)
enum UDPServerReport {
    struct Stream: Sendable {
        var id: Int
        var seconds: UDPSecondMarks
        var total: UDPMark
    }

    static let receiverHeader = "[ ID] Interval           Transfer     Bitrate         Jitter    Lost/Total Datagrams"
    static let senderHeader = "[ ID] Interval           Transfer     Bitrate         Total Datagrams"
    static let divider = "- - - - - - - - - - - - - - - - - - - - - - - - -"
    /// A tenth of the reporting interval.
    static let shortestLastInterval = 0.1

    /// `end` is the test's length in seconds; `isReceiver` says which side of the test the server was.
    static func text(streams: [Stream], end: Double, isReceiver: Bool) -> String {
        let header = isReceiver ? receiverHeader : senderHeader
        var lines = [header]
        let secondCount = streams.map(\.seconds.marks.count).max() ?? 0
        for second in 0 ... secondCount {
            let start = Double(second)
            let stop = second < secondCount ? start + 1 : end
            // Like iperf3, a last stretch too short to say anything is left to the totals.
            guard stop - start >= Self.shortestLastInterval else {
                continue
            }

            for stream in streams {
                let marks = stream.seconds.marks
                let before = second == 0 ? UDPMark() : marks[min(second, marks.count) - 1]
                let after = second < marks.count ? marks[second] : stream.total
                lines.append(line(stream.id, from: start, to: stop, before: before, after: after, isReceiver))
            }
        }
        lines += [divider, header]
        for stream in streams {
            let role = isReceiver ? "receiver" : "sender"
            lines.append(line(stream.id, from: 0, to: end, before: UDPMark(), after: stream.total, isReceiver) + role)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func line(
        _ id: Int,
        from start: Double,
        to end: Double,
        before: UDPMark,
        after: UDPMark,
        _ isReceiver: Bool
    ) -> String {
        let bytes = after.bytes - before.bytes
        let packets = after.packets - before.packets
        let interval = String(format: "[%3d] %6.2f-%-6.2f sec  %@  %@/sec  ", id, start, end, transfer(bytes),
                              bitrate(bytes, seconds: end - start))
        guard isReceiver else {
            return interval + "\(packets)  "
        }

        let lost = after.lost - before.lost
        let percent = packets > 0 ? Double(lost) / Double(packets) * 100 : 0
        return interval + String(format: "%5.3f ms  %d/%d (%.2g%%)  ", after.jitter * 1000, lost, packets, percent)
    }

    /// Binary units, as iperf3 writes a transfer: "129 KBytes", "1.25 MBytes".
    static func transfer(_ bytes: Int64) -> String {
        scaled(Double(bytes), base: 1024, units: ["Bytes", "KBytes", "MBytes", "GBytes"])
    }

    /// Decimal units, as iperf3 writes a rate: "1.05 Mbits".
    static func bitrate(_ bytes: Int64, seconds: Double) -> String {
        let bits = seconds > 0 ? Double(bytes) * 8 / seconds : 0
        return scaled(bits, base: 1000, units: ["bits", "Kbits", "Mbits", "Gbits"])
    }

    /// iperf3's `unit_snprintf`: two decimals below 10, one below 100, none above.
    private static func scaled(_ value: Double, base: Double, units: [String]) -> String {
        var value = value
        var unit = 0
        while value >= base * 0.99, unit < units.count - 1 {
            value /= base
            unit += 1
        }
        let format = value < 9.995 ? "%4.2f %@" : value < 99.95 ? "%4.1f %@" : "%4.0f %@"
        return String(format: format, value, units[unit])
    }
}
