//
//  TransferServiceIPerf3.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 01.12.2026.
//

import Dependencies

public extension TransferService {
    /// An iperf3 test against one port of a host. Retries wait on the registered `continuousClock`, resolved when
    /// this value is created.
    static var iperf3: TransferService {
        @Dependency(\.continuousClock) var clock

        return TransferService(start: { host, port, direction, configuration in
            let transfer = IPerf3Transfer(
                host: host,
                port: port,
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
