//
//  ServerLimitsTests.swift
//  IPerf3Tests
//
//  Created by Premysl Vlcek on 11.12.2026.
//

import IPerf3
import Testing

@Suite struct ServerLimitsTests {
    @Test(arguments: [
        (ClientRequest(), nil),
        (ClientRequest(direction: .both, parallelStreams: 128, durationSeconds: 80, blockSize: 1 << 20), nil),
        (ClientRequest(bitsPerSecond: 100_000_000), nil),
        (ClientRequest(isTCP: false), ErrorNumber.notImplemented),
        (ClientRequest(byteLimit: 1_048_576), ErrorNumber.notImplemented),
        (ClientRequest(blockLimit: 10), ErrorNumber.notImplemented),
        (ClientRequest(omitSeconds: 1), ErrorNumber.notImplemented),
        (ClientRequest(direction: .serverSends, bitsPerSecond: 100_000_000), ErrorNumber.notImplemented),
        (ClientRequest(direction: .both, bitsPerSecond: 100_000_000), ErrorNumber.notImplemented),
        (ClientRequest(durationSeconds: 81), ErrorNumber.durationExceeded),
        (ClientRequest(durationSeconds: 0), ErrorNumber.durationExceeded),
        (ClientRequest(parallelStreams: 0), ErrorNumber.tooManyStreams),
        (ClientRequest(parallelStreams: 129), ErrorNumber.tooManyStreams),
        (ClientRequest(blockSize: 0), ErrorNumber.blockSize),
        (ClientRequest(blockSize: (1 << 20) + 1), ErrorNumber.blockSize),
        (udp(), nil),
        (udp(direction: .serverSends, bitsPerSecond: 1_000_000_000), nil),
        (udp(direction: .serverSends, parallelStreams: 2, bitsPerSecond: 600_000_000), ErrorNumber.totalRate),
        (udp(direction: .serverSends, bitsPerSecond: 0), ErrorNumber.totalRate),
        (udp(direction: .both), ErrorNumber.notImplemented),
        (ClientRequest(isTCP: false, isUDP: true, blockSize: 1400, hasUDP64BitCounters: true), ErrorNumber.notImplemented),
        (udp(blockSize: 11), ErrorNumber.udpBlockSize),
        (udp(blockSize: 9217), ErrorNumber.udpBlockSize)
    ] as [(ClientRequest, Int32?)])
    func refusesWhatItDoesNotRun(request: ClientRequest, expected: Int32?) {
        #expect(ServerLimits().refusal(of: request) == expected)
    }
}

/// A UDP request as iperf3's client sends one: 1400-byte datagrams at 1 Mbit/s unless set.
private func udp(
    direction: ClientRequest.Direction = .clientSends,
    parallelStreams: Int = 1,
    blockSize: Int = 1400,
    bitsPerSecond: Int64 = 1_048_576
) -> ClientRequest {
    ClientRequest(
        isTCP: false,
        isUDP: true,
        direction: direction,
        parallelStreams: parallelStreams,
        blockSize: blockSize,
        bitsPerSecond: bitsPerSecond
    )
}
