//
//  Cookie.swift
//  IPerf3
//
//  Created by Premysl Vlcek on 28.11.2026.
//

import Foundation

/// The token that ties a test's connections together.
///
/// The client sends it first on the control connection and again first on every data connection; the server
/// matches the data connections to the test by it. iperf3's `make_cookie` writes 36 characters from a 32-letter
/// alphabet and a terminating NUL, 37 bytes in all, and the server reads exactly that many.
public struct Cookie: Sendable, Equatable {
    public static let length = 37

    /// iperf3's alphabet: the lowercase letters and the digits 2–7.
    static let alphabet = Array("abcdefghijklmnopqrstuvwxyz234567".utf8)

    /// The 37 bytes to send, NUL included.
    public let bytes: Data

    public init(using generator: inout some RandomNumberGenerator) {
        var bytes = (0 ..< Self.length - 1).map { _ in
            Self.alphabet[Int(generator.next(upperBound: UInt64(Self.alphabet.count)))]
        }
        bytes.append(0)
        self.bytes = Data(bytes)
    }

    /// A cookie from the system's random number generator.
    public static func random() -> Cookie {
        var generator = SystemRandomNumberGenerator()
        return Cookie(using: &generator)
    }
}
