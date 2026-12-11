//
//  LocalAddresses.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 11.12.2026.
//

import Darwin

/// One address of one network interface.
struct InterfaceAddress: Sendable, Equatable {
    var interface: String
    var address: String
    var isIPv6: Bool
}

/// The addresses a client on the same network can reach this device at.
enum LocalAddresses {
    /// Wi-Fi and Ethernet (`en…`) and a hotspot or Internet Sharing (`bridge…`); not cellular, VPNs, AirDrop or the
    /// loopback. IPv4 first, then IPv6. Self-assigned IPv4 (`169.254…`, no DHCP server) and link-local IPv6 (`fe80…`,
    /// which needs the interface written after it) are left out.
    static func shown(_ addresses: [InterfaceAddress]) -> [String] {
        let usable = addresses.filter { address in
            let isLAN = address.interface.hasPrefix("en") || address.interface.hasPrefix("bridge")
            let isLinkLocal = address.isIPv6
                ? address.address.lowercased().hasPrefix("fe80")
                : address.address.hasPrefix("169.254.")
            return isLAN && !isLinkLocal
        }
        var seen = Set<String>()
        return (usable.filter { !$0.isIPv6 } + usable.filter(\.isIPv6))
            .map(\.address)
            .filter { seen.insert($0).inserted }
    }

    /// Every address of every interface that's up.
    static func current() -> [InterfaceAddress] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else {
            return []
        }
        defer { freeifaddrs(first) }

        return sequence(first: first, next: { $0.pointee.ifa_next }).compactMap { entry in
            let interface = entry.pointee
            guard let socketAddress = interface.ifa_addr, interface.ifa_flags & UInt32(IFF_UP) != 0 else {
                return nil
            }

            let family = Int32(socketAddress.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else {
                return nil
            }

            let length = socklen_t(socketAddress.pointee.sa_len)
            let host = [CChar](unsafeUninitializedCapacity: Int(NI_MAXHOST)) { buffer, count in
                buffer.initialize(repeating: 0)
                count = getnameinfo(
                    socketAddress, length, buffer.baseAddress, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST
                ) == 0 ? buffer.count : 0
            }
            guard let address = host.withUnsafeBufferPointer({ $0.baseAddress.map { String(cString: $0) } }) else {
                return nil
            }

            return InterfaceAddress(
                interface: String(cString: interface.ifa_name),
                address: address,
                isIPv6: family == AF_INET6
            )
        }
    }
}
