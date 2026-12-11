//
//  LaunchOptions.swift
//  SpeedTestFeature
//
//  Created by Premysl Vlcek on 02.10.2026.
//

import Foundation

/// Launch arguments for the UI test and for trying the app out. Debug builds only: a release build ignores them.
enum LaunchOptions {
    /// Runs on the scripted clients (no network or ICMP) with a history kept in memory.
    static let isScriptedRun: Bool = {
        #if DEBUG
            ProcessInfo.processInfo.arguments.contains("-scriptedRun")
        #else
            false
        #endif
    }()

    /// `-proOwned`: Pro without a purchase, as if bought, so Pro features (iCloud sync, say) can be tried on a device.
    static let isProOwned: Bool = {
        #if DEBUG
            ProcessInfo.processInfo.arguments.contains("-proOwned")
        #else
            false
        #endif
    }()

    /// `-serve`: serves iperf3 tests on port 5201 from launch and logs them (category "Serve"), so `iperf3 -c` can
    /// test against the app before the Serve screen exists.
    static let isServing: Bool = {
        #if DEBUG
            ProcessInfo.processInfo.arguments.contains("-serve")
        #else
            false
        #endif
    }()

    /// `-iperf3Server <host>`: runs against the iperf3 server on that host, port 5201 (`iperf3 -s`), instead of the
    /// catalog's servers.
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
