//
//  ServeView.swift
//  ServeFeature
//
//  Created by Premysl Vlcek on 11.12.2026.
//

import ComposableArchitecture
import DesignSystem
import LopecastKit
import SwiftUI

#if os(iOS)
    import UIKit
#endif

/// The Serve screen: Start / Stop at the bottom, the addresses and port to test against, the test running now and the
/// last one.
@ViewAction(for: Serve.self)
public struct ServeView: View {
    @Bindable public var store: StoreOf<Serve>

    @Environment(\.scenePhase) private var scenePhase

    public init(store: StoreOf<Serve>) {
        self.store = store
    }

    public var body: some View {
        List {
            if store.isPro {
                content
            } else {
                locked
            }
        }
        .safeAreaInset(edge: .bottom) {
            if store.isPro {
                startStopButton
                    .frame(maxWidth: 360)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .background(.bar)
            }
        }
        .task {
            await send(.task).finish()
        }
        .onDisappear {
            send(.disappeared)
            #if os(iOS)
                UIApplication.shared.isIdleTimerDisabled = false
            #endif
        }
        .onChange(of: scenePhase) { _, newValue in
            send(.scenePhaseChanged(newValue))
        }
        #if os(iOS)
        .onChange(of: store.isServing) { _, isServing in
            // Keep the screen awake while serving: a locked iPhone goes to the background and stops.
            UIApplication.shared.isIdleTimerDisabled = isServing
        }
        #endif
    }

    /// Start Serving, Stop Serving, or Try Again after serving failed.
    private var startStopButton: some View {
        Button {
            send(store.isServing ? .stopTapped : .startTapped)
        } label: {
            buttonTitle
                .frame(maxWidth: .infinity)
        }
        .startStopButtonStyle(store.isServing ? .stop : .start)
        .accessibilityIdentifier("serveStartStopButton")
    }

    private var buttonTitle: Text {
        switch store.status {
        case .listening, .starting:
            Text(.serveStop)

        case .idle:
            Text(.serveStart)

        case .failed:
            Text(.serveRetry)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch store.status {
        case .idle:
            Section {
                Text(.serveIdle)
                portField
            } footer: {
                #if os(iOS)
                    Text(.serveAwake)
                #endif
            }

        case .starting:
            Section {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(.serveStarting)
                        .foregroundStyle(.secondary)
                }
            }

        case .listening:
            deviceSection
            nowSection
            lastTestSection

        case let .failed(error):
            Section {
                Text(message(for: error))
            }
            if case .portInUse = error {
                portSection
            }
        }
    }

    private var locked: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.largeTitle)
                    .foregroundStyle(Palette.download)
                    .accessibilityHidden(true)
                Text(.serveLocked)
                Button {
                    send(.unlockTapped)
                } label: {
                    Text(.serveUnlock)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("unlockServeButton")
            }
            .padding(.vertical, 8)
        }
    }

    private var deviceSection: some View {
        Section {
            if store.addresses.isEmpty {
                Text(.serveNoAddress)
                    .foregroundStyle(Palette.warning)
            }
            ForEach(store.addresses, id: \.self) { address in
                Text(verbatim: address)
                    .font(.title3.monospaced())
                    .textSelection(.enabled)
                    .accessibilityIdentifier("serveAddress")
            }
            portField
        } header: {
            Text(.serveDeviceHeader)
        } footer: {
            if let command {
                Text(.serveCommand(command))
                    .textSelection(.enabled)
            }
        }
    }

    private var portSection: some View {
        Section {
            portField
        }
    }

    private var portField: some View {
        LabeledContent {
            TextField(
                text: Binding(get: { store.portText }, set: { send(.portChanged($0)) }),
                prompt: Text(verbatim: "5201")
            ) {
                Text(.servePort)
            }
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .onSubmit {
                send(.portSubmitted)
            }
            #if os(iOS)
            .keyboardType(.numberPad)
            #endif
            .accessibilityIdentifier("servePortField")
        } label: {
            Text(.servePort)
        }
    }

    private var nowSection: some View {
        Section {
            if let test = store.test {
                Text(.serveTestWith(test.info.peer))
                if test.info.directions.contains(.received) {
                    speedRow(.serveReceived, samples: test.received, identifier: "serveReceived")
                }
                if test.info.directions.contains(.sent) {
                    speedRow(.serveSent, samples: test.sent, identifier: "serveSent")
                }
            } else {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(.serveWaiting)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text(.serveNowHeader)
        }
    }

    @ViewBuilder
    private var lastTestSection: some View {
        if let lastTest = store.lastTest {
            Section {
                switch lastTest {
                case let .finished(result):
                    Text(.serveTestWith(result.info.peer))
                    if let received = result.receivedMbps {
                        speedRow(.serveReceived, mbps: received, identifier: "serveLastReceived")
                    }
                    if let sent = result.sentMbps {
                        speedRow(.serveSent, mbps: sent, identifier: "serveLastSent")
                    }
                    if let udp = result.udp {
                        ResultRow(
                            title: Text(.serveUdpJitter),
                            value: udp.packets > 0
                                ? SpeedFormat.jitter(milliseconds: udp.jitterMilliseconds)
                                : SpeedFormat.placeholder,
                            accessibilityIdentifier: "serveLastUDPJitter"
                        )
                        ResultRow(
                            title: Text(.serveUdpLoss),
                            value: udp.lossPercent.map { SpeedFormat.percent($0) } ?? SpeedFormat.placeholder,
                            accessibilityIdentifier: "serveLastUDPLoss"
                        )
                    }

                case let .ended(peer, end):
                    Text(.serveTestWith(peer))
                    Text(message(for: end))
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text(.serveLastHeader)
            }
        }
    }

    private func speedRow(
        _ title: LocalizedStringResource,
        samples: [ThroughputSample],
        identifier: String
    ) -> some View {
        ResultRow(
            title: Text(title),
            value: samples.last.map { String(localized: .serveSpeed(SpeedFormat.mbps($0.currentMbps))) }
                ?? SpeedFormat.placeholder,
            accessibilityIdentifier: identifier
        )
    }

    private func speedRow(_ title: LocalizedStringResource, mbps: Double, identifier: String) -> some View {
        ResultRow(
            title: Text(title),
            value: String(localized: .serveSpeed(SpeedFormat.mbps(mbps))),
            accessibilityIdentifier: identifier
        )
    }

    /// `iperf3 -c <first address>`, with `-p` when the port isn't iperf3's default.
    private var command: String? {
        guard let address = store.addresses.first, case let .listening(port) = store.status else {
            return nil
        }

        return port == 5201 ? "iperf3 -c \(address)" : "iperf3 -c \(address) -p \(port)"
    }

    private func message(for error: ServeError) -> LocalizedStringResource {
        switch error {
        case let .portInUse(port):
            .serveErrorPortInUse(Int(port))

        case .localNetworkDenied:
            .serveErrorLocalNetworkDenied

        case .stopped:
            .serveErrorStopped
        }
    }

    private func message(for end: ServedTestEnd) -> LocalizedStringResource {
        switch end {
        case let .refused(code):
            .serveEndRefused(Int(code))

        case .clientGaveUp:
            .serveEndClientGaveUp

        case .timedOut:
            .serveEndTimedOut

        case .failed:
            .serveEndFailed
        }
    }
}

#Preview("Serving") {
    ServeView(store: Store(initialState: Serve.State()) {
        Serve()
    })
}
