//
//  UDPMeterTests.swift
//  LopecastKitTests
//
//  Created by Premysl Vlcek on 12.12.2026.
//

import Foundation
import IPerf3
@testable import LopecastKit
import Testing

@Suite struct UDPMeterTests {
    @Test(arguments: [
        (IPerf3Error.udpNoReply as any Error, UDPFailure?.some(.blocked)),
        (IPerf3Error.serverBusy, .failed),
        (CancellationError(), nil)
    ])
    func aFailureSaysWhetherUDPWasBlocked(error: any Error, expected: UDPFailure?) {
        #expect(UDPFailure.mapping(error) == expected)
    }

    /// A server whose report this can't read (one running with `-J`, or a format it doesn't know) still gives the
    /// upload one bar, its whole loss.
    @Test func anUnreadableReportIsOneIntervalForTheWholeUpload() {
        let total = UDPResult(jitterMilliseconds: 1, lost: 9, packets: 450)

        #expect(UDPMeasurement.intervals(serverOutput: "{}", total: total) == [
            UDPLossInterval(start: 0, end: 5, lost: 9, packets: 450)
        ])
    }
}
