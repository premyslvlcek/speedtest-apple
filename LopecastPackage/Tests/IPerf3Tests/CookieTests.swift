//
//  CookieTests.swift
//  IPerf3Tests
//
//  Created by Premysl Vlcek on 28.11.2026.
//

import Foundation
import IPerf3
import Testing

@Suite struct CookieTests {
    /// iperf3's alphabet, as seen in captured cookies such as `citnlk6q3vpxdziruvrf667ltjv3a6vzlvaf`.
    static let alphabet = Set("abcdefghijklmnopqrstuvwxyz234567".utf8)

    @Test func aCookieIs36LettersFromIPerf3sAlphabetAndANul() {
        let bytes = [UInt8](Cookie.random().bytes)

        #expect(bytes.count == 37)
        #expect(bytes.last == 0)
        #expect(bytes.dropLast().allSatisfy(Self.alphabet.contains))
    }

    @Test func everyLetterOfTheAlphabetCanBeDrawn() {
        // A generator that walks through every value the cookie can ask for: an off-by-one in the bound would
        // never produce "7", the last letter, or would run past the alphabet.
        var generator = CountingGenerator()
        var seen = Set<UInt8>()
        for _ in 0 ..< 2 {
            seen.formUnion(Cookie(using: &generator).bytes.dropLast())
        }

        #expect(seen == Self.alphabet)
    }

    @Test func twoCookiesDiffer() {
        #expect(Cookie.random() != Cookie.random())
    }
}

/// Returns 0, 1, 2, … scaled so that `next(upperBound: 32)` yields 0, 1, 2, …, 31, 0, …
private struct CountingGenerator: RandomNumberGenerator {
    private var count: UInt64 = 0

    mutating func next() -> UInt64 {
        // `next(upperBound:)` keeps the high 64 bits of `value × upperBound`, so value = n × 2^64 / 32 maps to n.
        defer { count = (count + 1) % 32 }
        return count << 59
    }
}
