//
//  UDPReceiveLedgerTests.swift
//  IPerf3Tests
//
//  Created by Premysl Vlcek on 12.12.2026.
//

import IPerf3
import Testing

@Suite struct UDPReceiveLedgerTests {
    static func header(_ sequence: UInt32, sentAtMicroseconds microseconds: UInt32 = 0) -> UDPDatagramHeader {
        UDPDatagramHeader(seconds: 0, microseconds: microseconds, sequence: sequence)
    }

    @Test func aGapCountsAsLost() {
        var ledger = UDPReceiveLedger()
        for sequence: UInt32 in [1, 2, 5] {
            ledger.record(Self.header(sequence), size: 100, arrivedAt: 0)
        }

        #expect(ledger.lost == 2)
        #expect(ledger.packets == 5)
        #expect(ledger.bytes == 300)
    }

    @Test func aLateDatagramTakesALossBack() {
        var ledger = UDPReceiveLedger()
        for sequence: UInt32 in [1, 3, 2] {
            ledger.record(Self.header(sequence), size: 100, arrivedAt: 0)
        }

        #expect(ledger.lost == 0)
        #expect(ledger.outOfOrder == 1)
        #expect(ledger.packets == 3)
    }

    /// Transit times of 10, 12 and 11 ms: the first sets the baseline, then each change moves the jitter 1/16 of
    /// the way: 2/16 ms, then that plus (1 − 2/16)/16 ms.
    @Test func jitterIsTheSmoothedChangeInTransitTime() {
        var ledger = UDPReceiveLedger()
        ledger.record(Self.header(1, sentAtMicroseconds: 0), size: 100, arrivedAt: 0.010)
        ledger.record(Self.header(2, sentAtMicroseconds: 1000), size: 100, arrivedAt: 0.013)
        ledger.record(Self.header(3, sentAtMicroseconds: 2000), size: 100, arrivedAt: 0.013)

        let expected = 0.002 / 16 + (0.001 - 0.002 / 16) / 16
        #expect(abs(ledger.jitter - expected) < 1e-12)
    }
}
