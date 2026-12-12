//
//  HistoryView.swift
//  HistoryFeature
//
//  Created by Premysl Vlcek on 02.10.2026.
//

import ComposableArchitecture
import DesignSystem
import Persistence
import ProFeature
import SwiftUI

/// The list of past results, shown in a sheet.
@ViewAction(for: History.self)
public struct HistoryView: View {
    @Bindable public var store: StoreOf<History>

    public init(store: StoreOf<History>) {
        self.store = store
    }

    public var body: some View {
        NavigationStack {
            List {
                ForEach(store.visibleEntries) { entry in
                    if entry.isServed {
                        ServedRow(entry: entry)
                    } else {
                        row(entry)
                            .contextMenu {
                                ShareResultLink(entry.shareCard)
                            }
                            .swipeActions(edge: .leading) {
                                ShareResultLink(entry.shareCard)
                                    .tint(Palette.download)
                            }
                    }
                }
                .onDelete { send(.deleteTapped($0)) }
                if store.hiddenCount > 0 {
                    hiddenRow
                }
            }
            .safeAreaInset(edge: .top) {
                kindPicker
            }
            .overlay {
                if store.shownEntries.isEmpty {
                    emptyView
                }
            }
            .navigationTitle(Text(.historyTitle))
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button {
                            send(.doneTapped)
                        } label: {
                            Text(.historyDone)
                        }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        exportMenu
                            .disabled(store.shownEntries.isEmpty)
                    }
                    ToolbarItem(placement: Self.clearPlacement) {
                        Button(role: .destructive) {
                            send(.clearTapped)
                        } label: {
                            Text(.historyClear)
                        }
                        .disabled(store.shownEntries.isEmpty)
                    }
                }
                .alert($store.scope(\.alert, action: \.alert))
                .sheet(item: $store.scope(\.paywall, action: \.paywall)) { paywallStore in
                    PaywallView(store: paywallStore)
                }
                .sheet(item: $store.scope(\.details, action: \.details)) { detailsStore in
                    StreamDetailsView(store: detailsStore)
                }
        }
        #if os(macOS)
        .frame(minWidth: 360, minHeight: 420)
        #endif
    }
}

extension HistoryView {
    /// A run with stream details opens them (or, without Pro, the paywall); older runs have none and don't react.
    @ViewBuilder
    private func row(_ entry: HistoryEntry) -> some View {
        if entry.hasStreamDetails {
            Button {
                send(.rowTapped(entry))
            } label: {
                HistoryRow(entry: entry)
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text(.historyDetailsHint))
        } else {
            HistoryRow(entry: entry)
        }
    }

    /// With Pro, CSV or JSON of every stored result of the kind on show through the share sheet; without it, the
    /// same button opens the paywall.
    @ViewBuilder
    private var exportMenu: some View {
        if store.isPro {
            Menu {
                shareLink(HistoryExport(store.shownEntries, kind: store.kind, format: .csv, exportedAt: .now)) {
                    Text(.historyExportCSV)
                }
                shareLink(HistoryExport(store.shownEntries, kind: store.kind, format: .json, exportedAt: .now)) {
                    Text(store.kind == .tests ? .historyExportJSON : .historyExportJSONServed)
                }
            } label: {
                exportLabel
            }
            .accessibilityIdentifier("exportButton")
        } else {
            Button {
                send(.exportTapped)
            } label: {
                exportLabel
            }
            .accessibilityIdentifier("exportButton")
        }
    }

    /// The share sheet's preview names the file it will share.
    private func shareLink(_ export: HistoryExport, label: () -> Text) -> some View {
        ShareLink(item: export, preview: SharePreview(Text(verbatim: export.fileName()))) {
            label()
        }
    }

    private var exportLabel: some View {
        Label {
            Text(.historyExport)
        } icon: {
            Image(systemName: "square.and.arrow.up.on.square")
        }
    }

    /// Runs or served tests, never both: their numbers mean different things.
    private var kindPicker: some View {
        Picker(selection: Binding(get: { store.kind }, set: { send(.kindChanged($0)) })) {
            Text(.historyKindTests).tag(History.Kind.tests)
            Text(.historyKindServed).tag(History.Kind.served)
        } label: {
            Text(.historyKindLabel)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .padding(.vertical, 8)
        .accessibilityIdentifier("historyKindPicker")
    }

    @ViewBuilder
    private var emptyView: some View {
        switch store.kind {
        case .tests:
            ContentUnavailableView {
                Label {
                    Text(.historyEmptyTitle)
                } icon: {
                    Image(systemName: "clock.arrow.circlepath")
                }
            } description: {
                Text(.historyEmptyMessage)
            }

        case .served:
            ContentUnavailableView {
                Label {
                    Text(.historyEmptyServedTitle)
                } icon: {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                }
            } description: {
                Text(.historyEmptyServedMessage)
            }
        }
    }

    /// The free version's last row: how many older runs are hidden, and the way to see them.
    private var hiddenRow: some View {
        HStack {
            Label {
                Text(.historyHidden(store.hiddenCount))
            } icon: {
                Image(systemName: "lock")
            }
            .foregroundStyle(.secondary)
            Spacer()
            Button {
                send(.unlockTapped)
            } label: {
                Text(.historyUnlock)
            }
            .buttonStyle(.borderless)
        }
        .accessibilityIdentifier("historyHiddenRow")
    }

    /// Opposite Done, as the HIG asks: the leading side of the navigation bar on iOS. On the Mac a sheet's
    /// toolbar sits at the bottom, where the destructive placement puts it on the left.
    private static var clearPlacement: ToolbarItemPlacement {
        #if os(iOS)
            .topBarLeading
        #else
            .destructiveAction
        #endif
    }
}

/// One result: where and when, the speeds and the ping, and the address the test ran from.
struct HistoryRow: View {
    let entry: HistoryEntry
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // At accessibility text sizes everything stacks: side by side, the date and the numbers break apart.
            header {
                Text(verbatim: "\(entry.serverName)\u{00A0}· \(entry.serverHost)")
                    .font(.headline)
                if !isStacked {
                    Spacer()
                }
                Text(entry.date, format: .dateTime.day().month().hour().minute())
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            values {
                speed(entry.downloadMbps, systemImage: "arrow.down", tint: Palette.download)
                    .accessibilityLabel(Text(.historyDownloadAccessibility(SpeedFormat.mbps(entry.downloadMbps))))
                if let upload = entry.uploadMbps {
                    speed(upload, systemImage: "arrow.up", tint: Palette.upload)
                        .accessibilityLabel(Text(.historyUploadAccessibility(SpeedFormat.mbps(upload))))
                }
                Text(verbatim: SpeedFormat.ping(milliseconds: entry.pingMilliseconds))
                    .foregroundStyle(.secondary)
                if let loaded = worstLoadedPing.map({ SpeedFormat.ping(milliseconds: $0) }) {
                    Text(.historyLoadedPing(loaded))
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(Text(.historyLoadedPingAccessibility(loaded)))
                }
            }
            .font(.body.monospacedDigit())
            if let loss = worstUDPLoss {
                UDPLine(lossPercent: loss, jitterMilliseconds: worstUDPJitter)
            }
            if let address = entry.ipAddress {
                ipText(address)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("historyRow")
    }

    private var isStacked: Bool {
        dynamicTypeSize.isAccessibilitySize
    }

    /// The row has room for one ping under load: the higher of the two, the one a call or a game would feel. The
    /// export keeps both.
    private var worstLoadedPing: Double? {
        [entry.downloadPingMilliseconds, entry.uploadPingMilliseconds].compactMap(\.self).max()
    }

    /// The same for UDP: the higher loss and the higher jitter of the two directions, maybe not the same one's.
    private var worstUDPLoss: Double? {
        [entry.udpDownloadLossPercent, entry.udpUploadLossPercent].compactMap(\.self).max()
    }

    private var worstUDPJitter: Double? {
        [entry.udpDownloadJitterMilliseconds, entry.udpUploadJitterMilliseconds].compactMap(\.self).max()
    }

    private var header: AnyLayout {
        isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
    }

    private var values: AnyLayout {
        isStacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 16))
    }

    /// The speed with an arrow in the direction's color.
    private func speed(_ mbps: Double, systemImage: String, tint: Color) -> some View {
        Label {
            Text(.historySpeed(SpeedFormat.mbps(mbps)))
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
        }
    }

    private func ipText(_ address: String) -> Text {
        if let provider = entry.ipProvider {
            Text(.historyIpWithProvider(address, provider))
        } else {
            Text(.historyIp(address))
        }
    }
}

/// One served test: the client and when, and the speeds from this device's side.
struct ServedRow: View {
    let entry: HistoryEntry
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            header {
                Text(.historyServedClient(entry.serverHost))
                    .font(.headline)
                if !isStacked {
                    Spacer()
                }
                Text(entry.date, format: .dateTime.day().month().hour().minute())
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            values {
                if let received = entry.receivedMbps {
                    speed(received, systemImage: "arrow.down", tint: Palette.download)
                        .accessibilityLabel(Text(.historyReceivedAccessibility(SpeedFormat.mbps(received))))
                }
                if let sent = entry.sentMbps {
                    speed(sent, systemImage: "arrow.up", tint: Palette.upload)
                        .accessibilityLabel(Text(.historySentAccessibility(SpeedFormat.mbps(sent))))
                }
            }
            .font(.body.monospacedDigit())
            if let loss = entry.udpLossPercent {
                UDPLine(lossPercent: loss, jitterMilliseconds: entry.udpJitterMilliseconds)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("historyServedRow")
    }

    private var isStacked: Bool {
        dynamicTypeSize.isAccessibilitySize
    }

    private var header: AnyLayout {
        isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
    }

    private var values: AnyLayout {
        isStacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 16))
    }

    /// Received points down, as data coming in; sent points up.
    private func speed(_ mbps: Double, systemImage: String, tint: Color) -> some View {
        Label {
            Text(.historySpeed(SpeedFormat.mbps(mbps)))
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
        }
    }
}

extension HistoryEntry {
    /// The picture a past run shares: the same values the row shows, without the address.
    var shareCard: ShareCardContent {
        ShareCardContent(
            downloadMbps: downloadMbps,
            uploadMbps: uploadMbps,
            pingMilliseconds: pingMilliseconds,
            serverName: serverName,
            date: date
        )
    }
}

/// A row's UDP loss and jitter, under its speeds.
private struct UDPLine: View {
    let lossPercent: Double
    let jitterMilliseconds: Double?

    var body: some View {
        let loss = SpeedFormat.percent(lossPercent)
        let jitter = SpeedFormat.jitter(milliseconds: jitterMilliseconds)
        Text(.historyUdp(loss, jitter))
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(.secondary)
            .accessibilityLabel(Text(.historyUdpAccessibility(loss, jitter)))
    }
}
