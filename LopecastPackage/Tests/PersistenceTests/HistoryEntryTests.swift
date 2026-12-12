//
//  HistoryEntryTests.swift
//  PersistenceTests
//
//  Created by Premysl Vlcek on 12.12.2026.
//

import Foundation
import LopecastKit
import SQLiteData
import Testing

@testable import Persistence

/// A served test as History stores it. Each test opens a fresh temporary database.
@Suite struct HistoryEntryTests {
    static let info = ServedTestInfo(peer: "192.0.2.7", directions: [.received], streams: 1, duration: .seconds(5))

    @Test(arguments: [
        (UDPResult(jitterMilliseconds: 0.4, lost: 3, packets: 300), 0.4, 1.0),
        (UDPResult(jitterMilliseconds: 0, lost: 0, packets: 0), nil, nil)
    ])
    func aServedUDPTestKeepsItsJitterAndLossWhenADatagramArrived(
        udp: UDPResult,
        jitter: Double?,
        loss: Double?
    ) async throws {
        let result = ServedTestResult(
            info: Self.info,
            receivedMbps: 1,
            sentMbps: nil,
            duration: .seconds(5),
            udp: udp
        )
        let database = try AppDatabase.make()

        try await database.write { db in
            try HistoryEntry.insert { HistoryEntry(id: UUID(), recordedAt: .now, served: result) }.execute(db)
        }

        let entry = try await database.read { db in
            try HistoryEntry.fetchOne(db)
        }
        #expect(entry?.udpJitterMilliseconds == jitter)
        #expect(entry?.udpLossPercent == loss)
    }
}
