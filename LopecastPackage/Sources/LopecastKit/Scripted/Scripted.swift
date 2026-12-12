//
//  Scripted.swift
//  LopecastKit
//
//  Created by Premysl Vlcek on 01.10.2026.
//

import Dependencies
import ICMP

// Scripted dependency clients: together they play a whole run in about 5 s with no network and no ICMP. Xcode
// previews get them as the preview values; the UI test switches them on at launch. Their delays run on the registered
// `continuousClock`, resolved when each value is created.

public extension ServerCatalog {
    /// Lists the fixture servers after a short moment.
    static var scripted: ServerCatalog {
        @Dependency(\.continuousClock) var clock
        return ServerCatalog(servers: {
            try? await clock.sleep(for: .milliseconds(150))
            return Fixtures.servers
        })
    }
}

public extension ClientIPLookup {
    /// Reports a documentation address.
    static var scripted: ClientIPLookup {
        ClientIPLookup(lookUp: { Fixtures.clientIP })
    }
}

public extension PingService {
    /// Answers with the fixture result for the host, each after its own delay, so results arrive one by one.
    static var scripted: PingService {
        @Dependency(\.continuousClock) var clock
        return PingService(
            ping: { host, configuration in
                let position = Fixtures.servers.firstIndex { $0.host == host } ?? 0
                try? await clock.sleep(for: .milliseconds(100) * (position + 1))
                return Fixtures.pingResult(forHost: host) ?? .noReply(sent: configuration.count)
            },
            loadedPings: { host, interval, _ in
                // The idle ping plus a queue that grows with the load, played as fast as the scripted transfer.
                let idle = Fixtures.pingResult(forHost: host)?.median ?? .milliseconds(20)
                // A local copy: the task below must not capture the property wrapper.
                let clock = clock
                let (stream, continuation) = AsyncStream.makeStream(of: PingReply.self)
                let task = Task {
                    var index = 0
                    while !Task.isCancelled {
                        let queue = Duration.milliseconds(min(index, 12) * 4)
                        continuation.yield(PingReply(sentAt: interval * index, rtt: idle + queue))
                        index += 1
                        try? await clock.sleep(for: .milliseconds(50))
                    }
                    continuation.finish()
                }
                continuation.onTermination = { _ in
                    task.cancel()
                }
                return stream
            }
        )
    }
}

public extension TransferMeter {
    /// A ramp at the real sample times (every 250 ms to the options' lengths), played faster: download samples 50 ms
    /// apart (3 s on screen with the standard 15 s), upload samples 25 ms apart. Then the streams' share of the peak.
    static var scripted: TransferMeter {
        @Dependency(\.continuousClock) var clock
        return TransferMeter(measure: { _, _, direction, options in
            let (peakMbps, duration, step): (Double, Duration, Duration) = switch direction {
            case .download:
                (486, options.downloadDuration, .milliseconds(50))

            case .upload:
                (92, options.uploadDuration, .milliseconds(25))
            }
            let samples = Fixtures.samples(peakMbps: peakMbps, duration: duration, interval: .milliseconds(250))
            let streams = Fixtures.streams(peakMbps: peakMbps, count: options.streams, direction: direction)

            let (stream, continuation) = AsyncThrowingStream.makeStream(
                of: MeterEvent.self,
                throwing: (any Error).self
            )
            let playback = Task { [clock, samples, streams, step, continuation] in
                for sample in samples {
                    do {
                        try await clock.sleep(for: step)
                    } catch {
                        continuation.finish()
                        return
                    }
                    continuation.yield(.sample(sample))
                }
                continuation.yield(.streams(streams))
                continuation.finish()
            }
            continuation.onTermination = { _ in
                playback.cancel()
            }
            return stream
        })
    }
}

public extension UDPMeter {
    /// Ten half-second download intervals with a little loss, 50 ms apart; an upload ends after 250 ms with the
    /// server's five seconds. 1 Mbit/s of 1400-byte datagrams is about 45 per half second.
    static var scripted: UDPMeter {
        @Dependency(\.continuousClock) var clock
        return UDPMeter(measure: { _, _, direction, _ in
            let lostPerInterval = [0, 0, 1, 0, 0, 0, 2, 0, 0, 0]
            let (stream, continuation) = AsyncThrowingStream.makeStream(
                of: UDPMeterEvent.self,
                throwing: (any Error).self
            )
            let playback = Task { [clock, continuation] in
                do {
                    switch direction {
                    case .download:
                        for (index, lost) in lostPerInterval.enumerated() {
                            try await clock.sleep(for: .milliseconds(50))
                            continuation.yield(.interval(UDPLossInterval(
                                start: Double(index) / 2,
                                end: Double(index + 1) / 2,
                                lost: lost,
                                packets: 45
                            )))
                        }
                        continuation.yield(.result(
                            UDPResult(jitterMilliseconds: 0.42, lost: 3, packets: 450),
                            intervals: []
                        ))

                    case .upload:
                        try await clock.sleep(for: .milliseconds(250))
                        let intervals = (0 ..< 5).map { second in
                            UDPLossInterval(
                                start: Double(second),
                                end: Double(second + 1),
                                lost: second == 2 ? 4 : 0,
                                packets: 90
                            )
                        }
                        continuation.yield(.result(
                            UDPResult(jitterMilliseconds: 1.1, lost: 4, packets: 450),
                            intervals: intervals
                        ))
                    }
                } catch {
                    continuation.finish()
                    return
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                playback.cancel()
            }
            return stream
        })
    }
}
