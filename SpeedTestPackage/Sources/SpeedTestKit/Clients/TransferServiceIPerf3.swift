//
//  TransferServiceIPerf3.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 01.12.2026.
//

import Dependencies

public extension TransferService {
    /// An iperf3 test against the server's host, on its URL's port (iperf3's 5201 when there's none). The token
    /// isn't used: iperf3 has no tokens. Retries wait on the registered `continuousClock`, resolved when this value is
    /// created.
    static var iperf3: TransferService {
        @Dependency(\.continuousClock) var clock

        return TransferService(start: { server, direction, _, configuration in
            let transfer = IPerf3Transfer(
                server: server,
                direction: direction,
                configuration: configuration,
                clock: clock
            )
            return TransferHandle(
                firstByte: { try await transfer.waitForFirstByte() },
                totalBytes: { transfer.totalBytes },
                isAlive: { transfer.isAlive },
                finish: { await transfer.finish() },
                cancel: { transfer.cancel() }
            )
        })
    }
}
