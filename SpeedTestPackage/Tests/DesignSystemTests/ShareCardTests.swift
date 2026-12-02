//
//  ShareCardTests.swift
//  DesignSystemTests
//
//  Created by Premysl Vlcek on 02.12.2026.
//

import Foundation
import ImageIO
import Testing

@testable import DesignSystem

@MainActor
@Suite struct ShareCardTests {
    /// The shared picture is a PNG of 1080 px a side, whatever the screen's scale.
    @Test func theCardIsASquarePNGOf1080Pixels() throws {
        let content = ShareCardContent(
            downloadMbps: 943.7, uploadMbps: 412.3, pingMilliseconds: 6.2, serverName: "Homelab", date: .now
        )

        let data = try SharedResult(content).pngData(locale: Locale(identifier: "en"))

        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == "public.png")
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 1080)
        #expect(image.height == 1080)
    }
}
