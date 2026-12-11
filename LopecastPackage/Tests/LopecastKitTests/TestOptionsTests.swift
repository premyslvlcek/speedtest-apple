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
        let stored = TestOptions(streams: 0, downloadSeconds: 600, uploadSeconds: 1)

        #expect(stored.clamped == TestOptions(streams: 1, downloadSeconds: 60, uploadSeconds: 5))
    }
}
