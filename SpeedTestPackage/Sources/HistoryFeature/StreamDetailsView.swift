//
//  StreamDetailsView.swift
//  HistoryFeature
//
//  Created by Premysl Vlcek on 07.12.2026.
//

import ComposableArchitecture
import DesignSystem
import SpeedTestKit
import SwiftUI

/// A section per direction, a row per stream: its number, a bar against the fastest stream, its speed and, for
/// download, its retransmits.
@ViewAction(for: StreamDetails.self)
public struct StreamDetailsView: View {
    public let store: StoreOf<StreamDetails>

    public init(store: StoreOf<StreamDetails>) {
        self.store = store
    }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent {
                        Text(store.date, format: .dateTime.day().month().year().hour().minute())
                    } label: {
                        Text(verbatim: store.serverName)
                    }
                }
                if !store.download.isEmpty {
                    Section {
                        streams(store.download, tint: Palette.download)
                    } header: {
                        Text(.detailsDownload)
                    } footer: {
                        if let retransmits = store.downloadRetransmits {
                            Text(.detailsDownloadFooter(retransmits))
                        }
                    }
                }
                if !store.upload.isEmpty {
                    Section {
                        streams(store.upload, tint: Palette.upload)
                    } header: {
                        Text(.detailsUpload)
                    } footer: {
                        Text(.detailsUploadFooter)
                    }
                }
            }
            .navigationTitle(Text(.detailsTitle))
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button {
                            send(.doneTapped)
                        } label: {
                            Text(.detailsDone)
                        }
                    }
                }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 420)
        #endif
    }

    private func streams(_ streams: [StreamStat], tint: Color) -> some View {
        ForEach(Array(streams.enumerated()), id: \.offset) { index, stream in
            StreamRow(number: index + 1, stream: stream, fastestMbps: store.fastestMbps, tint: tint)
        }
    }
}

private struct StreamRow: View {
    let number: Int
    let stream: StreamStat
    let fastestMbps: Double
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(.detailsStream(number))
                Spacer()
                Text(.historySpeed(SpeedFormat.mbps(stream.mbps)))
                    .monospacedDigit()
            }
            ProgressView(value: fastestMbps > 0 ? stream.mbps / fastestMbps : 0)
                .tint(tint)
                .accessibilityHidden(true)
            if let retransmits = stream.retransmits {
                Text(.detailsRetransmits(retransmits))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("streamRow")
    }
}
