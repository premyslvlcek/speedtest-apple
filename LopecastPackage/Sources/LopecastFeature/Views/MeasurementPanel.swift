//
//  MeasurementPanel.swift
//  LopecastFeature
//
//  Created by Premysl Vlcek on 01.10.2026.
//

import ComposableArchitecture
import DesignSystem
import LopecastKit
import SwiftUI

/// Phase label, big number, the four result fields and the inline notes.
struct MeasurementPanel: View {
    /// Read through the store, not a copy of its state: every value read here is observed, so each new sample
    /// redraws the live number and the elapsed time.
    let store: StoreOf<SpeedTest>

    var body: some View {
        VStack(spacing: 14) {
            BigNumber(store: store)

            LiveChart(store: store)

            ResultCard {
                ResultRow(
                    title: Text(.fieldServer),
                    value: store.serverString,
                    isPlaceholder: store.serverValue == .choosing,
                    accessibilityIdentifier: "serverField"
                )
                Divider()
                ResultRow(
                    title: Text(.fieldPing),
                    value: store.pingString,
                    spokenValue: store.spokenPing,
                    accessibilityIdentifier: "pingField"
                )
                Divider()
                ResultRow(
                    title: Text(.fieldJitter),
                    value: store.jitterString,
                    accessibilityIdentifier: "jitterField"
                )
                SpeedRows(store: store)
                Divider()
                ResultRow(
                    title: Text(.fieldLoadedPing),
                    value: store.loadedPingString,
                    spokenValue: store.spokenLoadedPing,
                    accessibilityIdentifier: "loadedPingField"
                )
                if store.runsUDP {
                    Divider()
                    ResultRow(
                        title: Text(.fieldUdpJitter),
                        value: store.udpJitterString,
                        spokenValue: store.spokenUDPJitter,
                        accessibilityIdentifier: "udpJitterField"
                    )
                    Divider()
                    ResultRow(
                        title: Text(.fieldUdpLoss),
                        value: store.udpLossString,
                        spokenValue: store.spokenUDPLoss,
                        accessibilityIdentifier: "udpLossField"
                    )
                }
            }

            if let clientIP = store.clientIP {
                ClientIPLine(clientIP: clientIP)
            }

            ForEach(store.notes, id: \.self) { note in
                MessageView(text: note.text, systemImage: note.systemImage, tint: Palette.warning)
            }

            if let failure = store.failure {
                MessageView(text: failure.message, systemImage: "exclamationmark.triangle", tint: Palette.error)
            }

            if let introduction = store.introduction {
                introduction.text
                    .font(.footnote)
                    .foregroundStyle(Palette.secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// The Download row, and the Upload row when upload is measured. Its own view, so a new sample redraws these rows,
/// not the whole panel. Each counts with the big number, so the two never disagree once a count ends.
private struct SpeedRows: View {
    let store: StoreOf<SpeedTest>

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Divider()
        downloadRow
        if store.measuresUpload {
            Divider()
            uploadRow
        }
    }

    @ViewBuilder
    private var downloadRow: some View {
        if let value = store.downloadValue {
            ResultRow(
                title: Text(.fieldDownload),
                number: value.mbps,
                format: SpeedTest.State.speedString(mbps:),
                spokenFormat: Self.spoken,
                tag: store.downloadTag,
                accessibilityIdentifier: "downloadField"
            )
            .animation(.counting(reduceMotion: reduceMotion), value: value.mbps)
        } else {
            ResultRow(
                title: Text(.fieldDownload),
                value: store.downloadString,
                accessibilityIdentifier: "downloadField"
            )
        }
    }

    @ViewBuilder
    private var uploadRow: some View {
        if case let .speed(value) = store.uploadValue {
            ResultRow(
                title: Text(.fieldUpload),
                number: value.mbps,
                format: SpeedTest.State.speedString(mbps:),
                spokenFormat: Self.spoken,
                tag: store.uploadTag,
                isSecondary: true,
                accessibilityIdentifier: "uploadField"
            )
            .animation(.counting(reduceMotion: reduceMotion), value: value.mbps)
        } else {
            ResultRow(
                title: Text(.fieldUpload),
                value: store.uploadString,
                isSecondary: true,
                accessibilityIdentifier: "uploadField"
            )
        }
    }

    /// "451 megabits per second", as the big number and the announcements say it.
    private static func spoken(_ mbps: Double) -> String {
        String(localized: .accessibilityMegabitsPerSecond(SpeedFormat.mbps(mbps)))
    }
}

private extension Animation {
    /// Counts to each sample over one sample interval, so the numbers are always moving, never jumping.
    static func counting(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .linear(duration: SpeedTest.configuration.sampleInterval.inSeconds)
    }
}

/// The phase label and the big number. Its own view, so a new sample redraws only this, not the whole panel.
private struct BigNumber: View {
    let store: StoreOf<SpeedTest>

    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 64
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 2) {
            ZStack(alignment: .top) {
                // At accessibility sizes a label can take two lines; keeping room for two stops the screen from
                // moving when the phase changes.
                if dynamicTypeSize.isAccessibilitySize {
                    Text(verbatim: "\u{00A0}\n\u{00A0}")
                        .hidden()
                }
                phaseLabel
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(store.phaseLabel.isWarning ? Palette.warning : Palette.secondaryText)
            .multilineTextAlignment(.center)
            // Wraps at large text sizes instead of truncating.
            .fixedSize(horizontal: false, vertical: true)
            // VoiceOver reads it once, as the big number's label.
            .accessibilityHidden(true)

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                number
                    .font(.system(size: size, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .animation(counting, value: store.bigNumber)

                // No unit without a number, so the dash sits in the middle.
                if store.bigNumber != nil {
                    Text(.unitMbps)
                        .font(.headline)
                        .foregroundStyle(Palette.secondaryText)
                        // At the largest sizes the unit would grow as big as the shrinking number.
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(store.phaseLabel.text)
            .accessibilityValue(accessibilityValue)
            .accessibilityAddTraits(.updatesFrequently)
            .accessibilityIdentifier("bigNumber")
        }
    }

    private var counting: Animation? {
        .counting(reduceMotion: reduceMotion)
    }

    /// The elapsed time in the label counts too: 0.3, 0.4, 0.5 s instead of 0.3, 0.5, 0.8.
    @ViewBuilder
    private var phaseLabel: some View {
        let label = store.phaseLabel
        if let seconds = label.seconds {
            AnimatedNumber(seconds) { label.withSeconds($0).text }
                .animation(counting, value: seconds)
        } else {
            label.text
        }
    }

    @ViewBuilder
    private var number: some View {
        if let value = store.bigNumber {
            AnimatedNumber(value) { Text(verbatim: SpeedFormat.mbps($0)) }
        } else {
            Text(verbatim: SpeedFormat.placeholder)
                // Light, so the dash doesn't read as a solid bar at this size.
                .fontWeight(.light)
                .foregroundStyle(Palette.secondaryText)
                // While a run works towards its first number (finding servers, pinging, connecting), a static dash
                // reads as frozen: a spinner in its place, in the same space, so nothing moves when the number arrives.
                .opacity(store.isRunning ? 0 : 1)
                .overlay {
                    if store.isRunning {
                        ProgressView()
                            .controlSize(.large)
                    }
                }
        }
    }

    /// Read quietly while it changes 4 times a second; the view announces the final value once.
    private var accessibilityValue: Text {
        guard let value = store.bigNumber else {
            return Text(.accessibilityNoValue)
        }

        return Text(.accessibilityMegabitsPerSecond(SpeedFormat.mbps(value)))
    }
}

/// The live graph under the big number. Its own view, so a new point redraws only the chart; without a graph an
/// empty space of the same height keeps the card from jumping when a run starts.
private struct LiveChart: View {
    let store: StoreOf<SpeedTest>

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 8) {
            // A row kept for the switch from the start, so the graph doesn't move when the run ends and it shows.
            ZStack {
                if !store.chartKinds.isEmpty {
                    kindPicker
                }
            }
            .frame(maxWidth: .infinity, minHeight: Self.pickerHeight, alignment: .leading)
            chart
        }
    }

    private static let pickerHeight: CGFloat = 28

    @ViewBuilder private var chart: some View {
        if let udp = store.udpSeries {
            UDPLossChart(download: udp.download, upload: udp.upload, duration: udp.duration)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        } else if let ping = store.pingSeries {
            PingChart(download: ping.download, upload: ping.upload, idle: ping.idle, duration: ping.duration)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        } else if let series = store.chartSeries {
            SpeedChart(
                points: series.points,
                average: series.average,
                duration: series.duration,
                tint: series.direction == .download ? Palette.download : Palette.upload
            )
            // New points slide in over one sample interval, like the numbers above.
            .animation(.counting(reduceMotion: reduceMotion), value: series.points)
            // The axis labels stop growing before they crowd out the graph; VoiceOver skips the chart anyway.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        } else {
            Color.clear
                .frame(height: SpeedChart.height)
        }
    }

    /// Download | Upload | Ping on an ended run. Ping without Pro opens the paywall and the graph stays.
    private var kindPicker: some View {
        Picker(selection: Binding(get: { store.chartKind }, set: { store.send(.view(.chartKindChanged($0))) })) {
            ForEach(store.chartKinds, id: \.self) { kind in
                switch kind {
                case .download:
                    Text(.fieldDownload).tag(kind)

                case .upload:
                    Text(.fieldUpload).tag(kind)

                case .ping:
                    Text(.fieldPing).tag(kind)

                case .udp:
                    Text(.chartKindUdp).tag(kind)
                }
            }
        } label: {
            Text(.chartPickerLabel)
        }
        .pickerStyle(.segmented)
        .fixedSize()
        .controlSize(.small)
        .accessibilityIdentifier("chartPicker")
    }
}

private struct MessageView: View {
    let text: Text
    let systemImage: String
    let tint: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: systemImage)
                .accessibilityHidden(true)
            text
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.footnote)
        .foregroundStyle(tint)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tint.opacity(0.12)))
    }
}

/// The public address the run started from, quietly under the card.
private struct ClientIPLine: View {
    let clientIP: ClientIP

    var body: some View {
        text
            .font(.footnote)
            .foregroundStyle(Palette.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
            .accessibilityIdentifier("ipField")
    }

    private var text: Text {
        if let provider = clientIP.provider {
            Text(.ipAddressWithProvider(clientIP.address, provider))
        } else {
            Text(.ipAddress(clientIP.address))
        }
    }
}
