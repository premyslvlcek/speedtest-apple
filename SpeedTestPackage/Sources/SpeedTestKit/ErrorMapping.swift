//
//  ErrorMapping.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 01.10.2026.
//

import Foundation
import IPerf3

public extension SpeedTestError {
    /// The mapping for a run. Every error that ends a run goes through it, in the transfer meter and in the
    /// reducer, so a run ends only with a `SpeedTestError`. `nil` means the run was cancelled (Stop): end quietly.
    static func mapping(_ error: any Error) -> SpeedTestError? {
        if let error = error as? SpeedTestError {
            return error
        }
        if isCancellation(error) {
            return nil
        }
        if let error = error as? URLError, error.isOffline {
            return .offline
        }
        if error as? IPerf3Error == .serverBusy {
            return .serverBusy
        }
        return .transferFailed
    }
}

extension SpeedTestError {
    /// Stop cancels the task. `URLSession` reports that as `URLError.cancelled`, everything else as
    /// `CancellationError`.
    static func isCancellation(_ error: any Error) -> Bool {
        if error is CancellationError {
            return true
        }
        if let error = error as? URLError, error.code == .cancelled {
            return true
        }
        return false
    }
}

extension URLError {
    /// The codes that mean this device has no usable network at all.
    var isOffline: Bool {
        switch code {
        case .dataNotAllowed, .internationalRoamingOff, .notConnectedToInternet:
            true

        default:
            false
        }
    }
}
