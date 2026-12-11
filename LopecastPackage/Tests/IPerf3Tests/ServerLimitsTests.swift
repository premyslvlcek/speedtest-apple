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
        (ClientRequest(blockSize: (1 << 20) + 1), ErrorNumber.blockSize)
    ] as [(ClientRequest, Int32?)])
    func refusesWhatItDoesNotRun(request: ClientRequest, expected: Int32?) {
        #expect(ServerLimits().refusal(of: request) == expected)
    }
}
