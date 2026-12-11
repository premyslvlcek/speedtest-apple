//
//  JSONFrameTests.swift
//  IPerf3Tests
//
//  Created by Premysl Vlcek on 28.11.2026.
//

import Foundation
import IPerf3
import Testing

@Suite struct JSONFrameTests {
    @Test func aFrameHasTheSameHeaderIPerf3Wrote() throws {
        // The captured download parameters went out as 00 00 00 8C and the 140-byte body.
        let body = try Fixture.data("reverse-parameters")

        let frame = JSONFrame.encode(body)

        #expect([UInt8](frame.prefix(4)) == [0x00, 0x00, 0x00, 0x8C])
        #expect(frame.dropFirst(4) == body)
    }

    @Test func theLengthReadsAllFourBytesHighFirst() throws {
        #expect(try JSONFrame.bodyLength(header: Data([0x00, 0x01, 0x02, 0x03])) == 0x010203)
    }

    @Test(arguments: [
        ([0x00, 0x00, 0x8C] as [UInt8], IPerf3Error.malformedFrame),
        ([0x00, 0x00, 0x00, 0x00], .malformedFrame),
        ([0x00, 0x10, 0x00, 0x01], .frameTooLarge(0x100001))
    ])
    func aBadHeaderIsRejected(header: [UInt8], error: IPerf3Error) {
        #expect(throws: error) {
            try JSONFrame.bodyLength(header: Data(header))
        }
    }
}
