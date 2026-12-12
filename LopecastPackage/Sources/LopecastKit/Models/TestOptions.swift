//
//  TestOptions.swift
//  LopecastKit
//
//  Created by Premysl Vlcek on 07.12.2026.
//

/// What a run asks of the server: how many parallel streams, and how long each direction measures. Free runs use
/// `standard`; Pro sets them in Test Options.
public struct TestOptions: Codable, Equatable, Sendable {
    /// Parallel data connections (iperf3's `-P`).
    public var streams: Int
    public var downloadSeconds: Int
    public var uploadSeconds: Int
    /// The UDP test's rate (iperf3's `-b`), one of `udpRates`.
    public var udpMbps: Int

    public init(streams: Int, downloadSeconds: Int, uploadSeconds: Int, udpMbps: Int = Self.standardUDPMbps) {
        self.streams = streams
        self.downloadSeconds = downloadSeconds
        self.uploadSeconds = uploadSeconds
        self.udpMbps = udpMbps
    }

    /// Four streams load most lines fully; 15 s of download and 10 s of upload keep a whole run under about 30 s.
    public static let standard = TestOptions(streams: 4, downloadSeconds: 15, uploadSeconds: 10)

    public static let streamRange = 1 ... 16
    public static let secondsRange = 5 ... 60
    /// iperf3's default, 1 Mbit/s, up to what a phone paces reliably datagram by datagram.
    public static let udpRates = [1, 10, 50, 100]
    public static let standardUDPMbps = 1

    /// Within the ranges: a stored value from an older or edited file can't ask a server for 0 streams. A UDP rate
    /// that isn't one of the choices is the standard one.
    public var clamped: TestOptions {
        TestOptions(
            streams: streams.clamped(to: Self.streamRange),
            downloadSeconds: downloadSeconds.clamped(to: Self.secondsRange),
            uploadSeconds: uploadSeconds.clamped(to: Self.secondsRange),
            udpMbps: Self.udpRates.contains(udpMbps) ? udpMbps : Self.standardUDPMbps
        )
    }

    public var downloadDuration: Duration {
        .seconds(downloadSeconds)
    }

    public var uploadDuration: Duration {
        .seconds(uploadSeconds)
    }
}

private extension Int {
    func clamped(to range: ClosedRange<Int>) -> Int {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
