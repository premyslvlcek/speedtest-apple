//
//  LocalAddressesTests.swift
//  SpeedTestKitTests
//
//  Created by Premysl Vlcek on 11.12.2026.
//

import Testing

@testable import SpeedTestKit

@Suite struct LocalAddressesTests {
    @Test func onlyAddressesOnTheLocalNetworkAreShownIPv4First() {
        let addresses = [
            InterfaceAddress(interface: "lo0", address: "127.0.0.1", isIPv6: false),
            InterfaceAddress(interface: "en0", address: "2001:db8::20", isIPv6: true),
            InterfaceAddress(interface: "en0", address: "fe80::1c2b:3a4d", isIPv6: true),
            InterfaceAddress(interface: "en0", address: "192.0.2.20", isIPv6: false),
            InterfaceAddress(interface: "pdp_ip0", address: "198.51.100.9", isIPv6: false),
            InterfaceAddress(interface: "utun3", address: "2001:db8:ffff::1", isIPv6: true),
            InterfaceAddress(interface: "awdl0", address: "fe80::aa", isIPv6: true),
            InterfaceAddress(interface: "en5", address: "169.254.10.4", isIPv6: false),
            InterfaceAddress(interface: "bridge100", address: "192.0.2.129", isIPv6: false),
            InterfaceAddress(interface: "en1", address: "192.0.2.20", isIPv6: false)
        ]

        #expect(LocalAddresses.shown(addresses) == ["192.0.2.20", "192.0.2.129", "2001:db8::20"])
    }
}
