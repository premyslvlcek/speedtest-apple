//
//  TestOptionsTests.swift
//  LopecastKitTests
//
//  Created by Premysl Vlcek on 07.12.2026.
//

import LopecastKit
import Testing

/// Stored options come from a file: whatever is in it, a run asks for something a server can do.
struct TestOptionsTests {
    @Test func valuesOutsideTheRangesAreBroughtIntoThem() {
        let stored = TestOptions(streams: 0, downloadSeconds: 600, uploadSeconds: 1, udpMbps: 7)

        // A UDP rate that isn't one of the choices is the standard one.
        #expect(stored.clamped == TestOptions(streams: 1, downloadSeconds: 60, uploadSeconds: 5, udpMbps: 1))
    }
}
