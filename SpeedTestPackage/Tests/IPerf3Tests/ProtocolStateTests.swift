//
//  ProtocolStateTests.swift
//  IPerf3Tests
//
//  Created by Premysl Vlcek on 28.11.2026.
//

import Foundation
import IPerf3
import Testing

@Suite struct ProtocolStateTests {
    @Test func theServersBytesFromACapturedTestDecodeInOrder() {
        // Every byte iperf 3.22.1's server wrote on the control connection outside the JSON frames, in order.
        let captured: [UInt8] = [0x09, 0x0A, 0x01, 0x02, 0x0D, 0x0E]

        #expect(captured.map(ProtocolState.init(byte:)) == [
            .parameterExchange, .createStreams, .testStart, .testRunning, .exchangeResults, .displayResults
        ])
    }

    @Test func theNegativeStatesTravelAsTheirBitPattern() {
        // Captured: 0xFF from a busy server, 0xFE before a server error. Read as unsigned they'd be 255 and 254.
        #expect(ProtocolState(byte: 0xFF) == .accessDenied)
        #expect(ProtocolState(byte: 0xFE) == .serverError)
        #expect(ProtocolState.done.byte == 0x10)
    }

    @Test func aStateIPerf3OnlyUsesInsideOneProcessIsRejected() {
        // 5 is STREAM_BEGIN and 15 IPERF_START: neither is ever sent, so reading one means a broken stream.
        #expect(ProtocolState(byte: 0x05) == nil)
        #expect(ProtocolState(byte: 0x0F) == nil)
    }
}

@Suite struct ServerErrorPayloadTests {
    @Test func theCapturedPayloadDecodes() {
        // A real server's answer to a 2 GB block size: SERVER_ERROR, i_errno 7 (IEBLOCKSIZE), errno 0.
        let payload = Data([0x00, 0x00, 0x00, 0x07, 0x00, 0x00, 0x00, 0x00])

        #expect(IPerf3Error(serverErrorPayload: payload) == .serverError(code: 7, systemError: 0))
    }

    @Test func bothNumbersAreBigEndianAndSigned() {
        let payload = Data([0x00, 0x00, 0x01, 0x02, 0xFF, 0xFF, 0xFF, 0xFE])

        #expect(IPerf3Error(serverErrorPayload: payload) == .serverError(code: 258, systemError: -2))
    }

    @Test func aPayloadOfAnotherLengthIsRejected() {
        #expect(IPerf3Error(serverErrorPayload: Data([0x00, 0x00, 0x00, 0x07])) == nil)
    }

    @Test func theRefusalOfATooLongTestMatchesIPerf3sOwnServer() throws {
        let reply = Data([ProtocolState.parameterExchange.byte, ProtocolState.serverError.byte])
            + IPerf3Error.serverErrorPayload(code: ErrorNumber.durationExceeded)

        #expect(try reply == Fixture.data("over-cap-reply", extension: "bin"))
    }
}
