//
//  ServerFieldsTests.swift
//  ServersFeatureTests
//
//  Created by Premysl Vlcek on 02.12.2026.
//

import Testing

@testable import ServersFeature

/// The form's rules: what a typed host and port become, and what they're refused for.
@Suite struct ServerFieldsTests {
    @Test func theFieldsAreTrimmedAndAnEmptyNameBecomesTheHost() {
        let fields = ServerFields(name: "  ", host: " nas.local \n", port: " 5202 ")

        #expect(fields.validated == .success(.init(name: "nas.local", host: "nas.local", port: 5202)))
    }

    /// The brackets of an IPv6 address go: the address the app shows adds them back.
    @Test func anIPv6AddressLosesItsBrackets() {
        let fields = ServerFields(name: "Router", host: "[fd00::1]", port: "5201")

        #expect(fields.validated == .success(.init(name: "Router", host: "fd00::1", port: 5201)))
    }

    @Test(arguments: [
        ("", "5201", ServerFields.Problem.hostMissing),
        ("https://nas.local", "5201", .hostInvalid),
        // One colon is a port after the host; an IPv6 address has at least two.
        ("nas.local:5201", "5201", .hostInvalid),
        ("nas.local", "65536", .portInvalid),
        ("nas.local", "port", .portInvalid)
    ])
    func whatIsRefused(host: String, port: String, problem: ServerFields.Problem) {
        let fields = ServerFields(name: "", host: host, port: port)

        #expect(fields.validated == .failure(problem))
    }
}
