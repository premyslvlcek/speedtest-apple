//
//  ShareCard.swift
//  DesignSystem
//
//  Created by Premysl Vlcek on 02.12.2026.
//

import CoreTransferable
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// What a shared result shows. No address or provider: a picture posted somewhere shouldn't say where it was taken.
public struct ShareCardContent: Equatable, Sendable {
    public let downloadMbps: Double
    public let uploadMbps: Double?
    public let pingMilliseconds: Double?
    public let serverName: String
    public let date: Date

    public init(downloadMbps: Double, uploadMbps: Double?, pingMilliseconds: Double?, serverName: String, date: Date) {
        self.downloadMbps = downloadMbps
        self.uploadMbps = uploadMbps
        self.pingMilliseconds = pingMilliseconds
        self.serverName = serverName
        self.date = date
    }
}

/// A result as a square PNG, 1080 × 1080, drawn only when the share sheet asks for it.
public struct SharedResult: Transferable, Sendable {
    public let content: ShareCardContent

    public init(_ content: ShareCardContent) {
        self.content = content
    }

    /// The card's size in points; rendered at 3× it's 1080 px a side, what most feeds show without scaling.
    static let side: CGFloat = 360
    static let scale: CGFloat = 3

    public static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { result in
            try await result.pngData()
        }
        .suggestedFileName("Lopecast.png")
    }

    enum RenderError: Error {
        case noImage
    }

    @MainActor
    func pngData(locale: Locale = .current) throws -> Data {
        let renderer = ImageRenderer(content: ShareCardView(content: content).environment(\.locale, locale))
        renderer.scale = Self.scale
        guard let image = renderer.cgImage else {
            throw RenderError.noImage
        }

        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw RenderError.noImage
        }

        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw RenderError.noImage
        }

        return data as Data
    }
}

/// The Share button for a result: it opens the system share sheet with the card.
public struct ShareResultLink: View {
    let content: ShareCardContent

    public init(_ content: ShareCardContent) {
        self.content = content
    }

    public var body: some View {
        ShareLink(item: SharedResult(content), preview: SharePreview(Text(.shareTitle))) {
            Label {
                Text(.shareButton)
            } icon: {
                Image(systemName: "square.and.arrow.up")
            }
        }
        .accessibilityIdentifier("shareButton")
    }
}

/// The card itself: always dark, whatever the sharer's appearance, so it looks the same in every feed.
struct ShareCardView: View {
    let content: ShareCardContent

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                // The brand, not a translatable word.
                Text(verbatim: "Lopecast")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                Spacer()
                Text(content.date, format: .dateTime.day().month().year().hour().minute())
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Self.secondary)
            }

            Spacer()

            Label {
                Text(.shareDownload)
            } icon: {
                Image(systemName: "arrow.down")
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Self.download)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: SpeedFormat.mbps(content.downloadMbps))
                    .font(.system(size: 72, weight: .bold, design: .rounded).monospacedDigit())
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                Text(verbatim: "Mbps")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Self.secondary)
            }

            Spacer()

            HStack(alignment: .top, spacing: 32) {
                if let upload = content.uploadMbps {
                    value(
                        .shareUpload,
                        SpeedFormat.mbps(upload) + "\u{00A0}Mbps",
                        systemImage: "arrow.up",
                        tint: Self.upload
                    )
                }
                value(.sharePing, SpeedFormat.ping(milliseconds: content.pingMilliseconds), systemImage: "timer",
                      tint: Self.secondary)
            }
            Text(verbatim: content.serverName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Self.secondary)
                .lineLimit(1)
                .padding(.top, 16)
        }
        .foregroundStyle(.white)
        .padding(28)
        .frame(width: SharedResult.side, height: SharedResult.side)
        .background(
            LinearGradient(colors: [Self.backgroundTop, Self.backgroundBottom], startPoint: .top, endPoint: .bottom)
        )
        .environment(\.colorScheme, .dark)
    }

    private func value(_ title: LocalizedStringResource, _ value: String, systemImage: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label {
                Text(title)
            } icon: {
                Image(systemName: systemImage)
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(tint)
            Text(verbatim: value)
                .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
        }
    }

    private static let backgroundTop = Color(red: 0x10 / 255, green: 0x16 / 255, blue: 0x2E / 255)
    private static let backgroundBottom = Color(red: 0x05 / 255, green: 0x08 / 255, blue: 0x14 / 255)
    private static let download = Color(red: 0x3D / 255, green: 0x8B / 255, blue: 0xFF / 255)
    private static let upload = Color(red: 0x9B / 255, green: 0x7B / 255, blue: 0xFF / 255)
    private static let secondary = Color.white.opacity(0.6)
}

#Preview {
    ShareCardView(content: ShareCardContent(
        downloadMbps: 943.7, uploadMbps: 412.3, pingMilliseconds: 6.2, serverName: "Homelab", date: .now
    ))
}
