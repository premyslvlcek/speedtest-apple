//
//  ErrorMappingTests.swift
//  SpeedTestKitTests
//
//  Created by Premysl Vlcek on 01.10.2026.
//

import Foundation
import IPerf3
import Network
import Testing

@testable import SpeedTestKit

@Suite struct ErrorMappingTests {
    @Test(arguments: [
        URLError(.notConnectedToInternet),
        URLError(.dataNotAllowed),
        URLError(.internationalRoamingOff)
    ])
    func aDeviceWithoutANetworkIsOffline(error: URLError) {
        #expect(SpeedTestError.mapping(error) == .offline)
    }

    @Test func cancellationEndsTheRunQuietly() {
        #expect(SpeedTestError.mapping(CancellationError()) == nil)
        #expect(SpeedTestError.mapping(URLError(.cancelled)) == nil)
    }

    @Test func aSpeedTestErrorPassesThroughUnchanged() {
        // Not the fallback, so only the pass-through can produce it.
        #expect(SpeedTestError.mapping(SpeedTestError.connectionLost) == .connectionLost)
    }

    @Test func aServerRunningAnotherTestIsBusy() {
        #expect(SpeedTestError.mapping(IPerf3Error.serverBusy) == .serverBusy)
    }

    @Test func anythingElseIsATransferFailure() {
        #expect(SpeedTestError.mapping(IPerf3Error.serverTerminated) == .transferFailed)
        #expect(SpeedTestError.mapping(NWError.posix(.ECONNREFUSED)) == .transferFailed)
    }
}
