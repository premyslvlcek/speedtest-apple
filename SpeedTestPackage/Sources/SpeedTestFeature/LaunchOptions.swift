//
//  LaunchOptions.swift
//  SpeedTestFeature
//
//  Created by Premysl Vlcek on 02.10.2026.
//

import Foundation

/// Launch arguments for the UI test and for trying the app out. Debug builds only: a release build ignores them.
enum LaunchOptions {
    /// Runs on the scripted clients (no network, location or ICMP) with a history kept in memory.
    static let isScriptedRun: Bool = {
        #if DEBUG
            ProcessInfo.processInfo.arguments.contains("-scriptedRun")
        #else
            false
        #endif
    }()

    /// `-iperf3Server <host>`: runs against the iperf3 server on that host, port 5201 (`iperf3 -s`), instead of the
    /// directory's servers. No location; ping and the device's address stay live.
    static let iperf3Server: String? = {
        #if DEBUG
            let arguments = ProcessInfo.processInfo.arguments
            guard let index = arguments.firstIndex(of: "-iperf3Server"), arguments.indices.contains(index + 1) else {
                return nil
            }

            return arguments[index + 1]
        #else
            nil
        #endif
    }()
}
