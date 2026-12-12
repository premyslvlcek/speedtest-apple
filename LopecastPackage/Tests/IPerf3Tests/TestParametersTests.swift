//
//  TestParametersTests.swift
//  IPerf3Tests
//
//  Created by Premysl Vlcek on 28.11.2026.
//

import Foundation
import IPerf3
import Testing

@Suite struct TestParametersTests {
    @Test(arguments: [
        (TestParameters.Direction.download, "reverse-parameters"),
        (.upload, "upload-parameters")
    ])
    func theParametersMatchWhatIPerf3sOwnClientSends(direction: TestParameters.Direction, fixture: String) throws {
        let parameters = TestParameters(
            direction: direction,
            parallelStreams: 3,
            durationSeconds: 1,
            clientVersion: "3.22.1"
        )

        let encoded = try JSONEncoder().encode(parameters)
        let object = try #require(try JSONSerialization.jsonObject(with: encoded) as? NSDictionary)

        #expect(try object == (Fixture.object(fixture)))
    }

    @Test(arguments: [
        (TestParameters.Direction.download, "udp-reverse-parameters"),
        (.upload, "udp-upload-parameters")
    ])
    func theUDPParametersMatchWhatIPerf3sOwnClientSends(
        direction: TestParameters.Direction,
        fixture: String
    ) throws {
        let parameters = TestParameters(
            transport: .udp(bitsPerSecond: TestParameters.defaultUDPBitsPerSecond),
            direction: direction,
            parallelStreams: 1,
            durationSeconds: 1,
            blockSize: TestParameters.defaultDatagramSize,
            clientVersion: "3.22.1"
        )

        let encoded = try JSONEncoder().encode(parameters)
        let object = try #require(try JSONSerialization.jsonObject(with: encoded) as? NSDictionary)

        #expect(try object == (Fixture.object(fixture)))
    }

    @Test func askingForTheServersOutputMatchesIPerf3sOwnClient() throws {
        let parameters = TestParameters(
            transport: .udp(bitsPerSecond: TestParameters.defaultUDPBitsPerSecond),
            direction: .upload,
            parallelStreams: 1,
            durationSeconds: 2,
            blockSize: TestParameters.defaultDatagramSize,
            clientVersion: "3.22.1",
            asksForServerOutput: true
        )

        let encoded = try JSONEncoder().encode(parameters)
        let object = try #require(try JSONSerialization.jsonObject(with: encoded) as? NSDictionary)

        #expect(try object == (Fixture.object("udp-server-output-parameters")))
    }
}
