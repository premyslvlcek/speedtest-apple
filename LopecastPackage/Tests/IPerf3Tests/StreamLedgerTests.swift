//
//  StreamLedgerTests.swift
//  IPerf3Tests
//
//  Created by Premysl Vlcek on 29.11.2026.
//

@testable import IPerf3
import Testing

@Suite struct StreamLedgerTests {
    @Test func bytesCountPerDataConnectionAndOnlyTheFirstAreTheFirstByte() {
        var ledger = StreamLedger(streams: 3)

        let first = ledger.count(100, stream: 2)
        let second = ledger.count(40, stream: 0)

        #expect(first)
        #expect(!second)
        #expect(ledger.bytes == [40, 0, 100])
    }

    @Test func bytesAfterTheTestStoppedDontCount() {
        var ledger = StreamLedger(streams: 1)
        _ = ledger.count(100, stream: 0)

        ledger.stop()
        _ = ledger.count(50, stream: 0)

        #expect(ledger.bytes == [100])
    }

    @Test func aLostDataConnectionEndsTheTestOnlyWhileItRuns() {
        var running = StreamLedger(streams: 2)
        var stopped = StreamLedger(streams: 2)
        stopped.stop()

        running.loseStream()
        stopped.loseStream()

        #expect(running.hasLostStream)
        #expect(!stopped.hasLostStream)
    }
}
