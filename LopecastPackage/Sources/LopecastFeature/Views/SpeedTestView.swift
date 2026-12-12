//
//  SpeedTestView.swift
//  LopecastFeature
//
//  Created by Premysl Vlcek on 01.10.2026.
//

import ComposableArchitecture
import DesignSystem
import HistoryFeature
import ProFeature
import ServeFeature
import ServersFeature
import SwiftUI

#if os(iOS)
    import UIKit
#endif

@ViewAction(for: SpeedTest.self)
struct SpeedTestView: View {
    @Bindable var store: StoreOf<SpeedTest>

    @Environment(\.scenePhase) private var scenePhase
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    /// Whether the detail beside the sidebar has room for two panes. Measured, not the size class: iPad portrait is
    /// regular width, but the sidebar beside the test leaves room for one column only.
    @State private var isDetailWide = true
    #if os(macOS)
        /// Held while a test runs, so App Nap doesn't delay the sample timer of a hidden window.
        @State private var activity: (any NSObjectProtocol)?
    #endif

    var body: some View {
        layout
            .sheet(item: $store.scope(\.history, action: \.history)) { historyStore in
                HistoryView(store: historyStore)
            }
            .sheet(item: $store.scope(\.paywall, action: \.paywall)) { paywallStore in
                PaywallView(store: paywallStore)
            }
            .sheet(item: $store.scope(\.options, action: \.options)) { optionsStore in
                TestOptionsView(store: optionsStore)
            }
            .sheet(item: $store.scope(\.details, action: \.details)) { detailsStore in
                StreamDetailsView(store: detailsStore)
            }
            .task {
                await send(.task).finish()
            }
            .onChange(of: scenePhase) { _, newValue in
                send(.scenePhaseChanged(newValue))
            }
            .onChange(of: store.phase) {
                announce()
            }
            .sensoryFeedback(.success, trigger: store.phase) { _, newValue in
                newValue == .finished
            }
        #if os(iOS)
            .onChange(of: store.isRunning) { _, isRunning in
                // Keep the screen awake during a test. Not `initial: true`: at launch nothing is running anyway.
                UIApplication.shared.isIdleTimerDisabled = isRunning
            }
        #endif
        #if os(macOS)
            .onChange(of: store.isRunning) { _, isRunning in
                if isRunning {
                    activity = ProcessInfo.processInfo.beginActivity(
                        options: .userInitiatedAllowingIdleSystemSleep,
                        reason: "Speed test"
                    )
                } else if let activity {
                    ProcessInfo.processInfo.endActivity(activity)
                    self.activity = nil
                }
        }
        #endif
    }

    /// The servers sidebar on the Mac and on any regular-width iOS screen (iPad, an open iPhone Duo), beside the test
    /// rather than over it; one column with a server menu in compact width. Driven by the size class, not the device,
    /// so iPad Split View and the iPhone Duo need no special case.
    @ViewBuilder
    private var layout: some View {
        if usesTwoPanes {
            NavigationSplitView {
                ServerSidebar(store: store.scope(\.servers, action: \.servers), isLocked: store.isRunning)
                    .navigationTitle(Text(.serversTitle))
                    .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 320)
            } detail: {
                titled(modeContent(detail))
            }
            .navigationSplitViewStyle(.balanced)
        } else {
            NavigationStack {
                titled(modeContent(singleColumn(showsServerPicker: true)))
            }
            .sheet(isPresented: $store.isManagingServers.sending(\.view.manageServersChanged)) {
                ServerManagerView(store: store.scope(\.servers, action: \.servers))
            }
        }
    }

    /// Two panes when there's room beside the sidebar, else one column; the sidebar is the server picker then.
    private var detail: some View {
        Group {
            if isDetailWide {
                twoPanes
            } else {
                singleColumn(showsServerPicker: false)
            }
        }
        // The space offered, not the content's size: two panes that don't fit overflow and would measure as wide.
        .frame(minWidth: 0, maxWidth: .infinity)
        .onGeometryChange(for: Bool.self) { proxy in
            proxy.size.width >= Layout.twoPanesMinimumWidth
        } action: { isWide in
            isDetailWide = isWide
        }
    }

    /// The test, or the Serve screen in its place.
    @ViewBuilder
    private func modeContent(_ test: some View) -> some View {
        switch store.mode {
        case .test:
            test

        case .serve:
            ServeView(store: store.scope(\.serve, action: \.serve))
        }
    }

    /// The app's title, the Test / Serve switch and the buttons over the content.
    private func titled(_ content: some View) -> some View {
        content
            .navigationTitle(Text(.appTitle))
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
            .toolbar {
                ToolbarItem(placement: .principal) {
                    modePicker
                }
                if !store.isPro {
                    ToolbarItem(placement: .primaryAction) {
                        proButton
                    }
                }
                if store.mode == .test {
                    ToolbarItem(placement: .primaryAction) {
                        optionsButton
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    historyButton
                }
            }
    }

    private var usesTwoPanes: Bool {
        #if os(macOS)
            true
        #else
            horizontalSizeClass == .regular
        #endif
    }

    /// Compact width, or a narrow detail beside the sidebar: everything in one list, the button pinned at the bottom.
    private func singleColumn(showsServerPicker: Bool) -> some View {
        List {
            Section {
                measurementPanel
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            if showsServerPicker {
                Section {
                    ServerPicker(store: store.scope(\.servers, action: \.servers), isLocked: store.isRunning) {
                        send(.manageServersChanged(true))
                    }
                }
            }
            uploadSection
            udpSection
            serversSection
        }
        .speedTestListStyle()
        .safeAreaInset(edge: .bottom) {
            startStopButton
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.bar)
        }
    }

    /// Regular width, and always on the Mac: the measurement and the button on the left, the upload switch and the servers on the right.
    /// The measurement is the brief's screen, so its pane takes the space; the servers pane stays narrow.
    private var twoPanes: some View {
        HStack(spacing: 0) {
            ScrollView {
                measurementPanel
                    .frame(maxWidth: 560)
                    .padding(20)
                    .frame(maxWidth: .infinity)
            }
            .frame(minWidth: 340, maxWidth: .infinity)
            .layoutPriority(1)
            .safeAreaInset(edge: .bottom) {
                startStopButton
                    .frame(maxWidth: 360)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
                    .background(.bar)
            }

            Divider()

            List {
                uploadSection
                udpSection
                serversSection
            }
            .speedTestListStyle()
            .frame(minWidth: 280, idealWidth: 320, maxWidth: 320)
        }
        .background(Palette.screenBackground)
    }

    private var measurementPanel: some View {
        MeasurementPanel(store: store)
    }

    private var uploadSection: some View {
        Section {
            Toggle(isOn: Binding(get: { store.measuresUpload }, set: { send(.uploadToggled($0)) })) {
                Text(.settingsMeasureUpload)
            }
            .disabled(store.isRunning)
            .accessibilityIdentifier("uploadToggle")
        } footer: {
            Text(
                .settingsMeasureUploadFootnote(
                    store.nextRunOptions.uploadSeconds,
                    store.nextRunOptions.downloadSeconds
                )
            )
        }
    }

    /// Pro: without it the switch opens the paywall.
    private var udpSection: some View {
        Section {
            Toggle(isOn: Binding(get: { store.isPro && store.measuresUDP }, set: { send(.udpToggled($0)) })) {
                Label {
                    Text(.settingsMeasureUDP)
                } icon: {
                    if !store.isPro {
                        Image(systemName: "lock.fill")
                    }
                }
                .labelStyle(.titleAndIcon)
            }
            .disabled(store.isRunning)
            .accessibilityIdentifier("udpToggle")
        } footer: {
            Text(.settingsMeasureUDPFootnote(
                Int(SpeedTest.configuration.udpDuration.inSeconds),
                store.nextRunOptions.udpMbps
            ))
        }
    }

    private var serversSection: some View {
        ServersSection(
            candidates: store.candidates,
            selectedID: store.selection?.server.id
        )
    }

    /// The one button, and Share and Stream Details beside it once a run has finished.
    private var startStopButton: some View {
        HStack(spacing: 12) {
            StartStopButton(title: store.buttonTitle) {
                send(store.buttonAction)
            }
            if let shareCard = store.shareCard {
                ShareResultLink(shareCard)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.circle)
                    .controlSize(.large)
            }
            if store.streamDetails != nil {
                // Shown to everyone: without Pro it opens the paywall.
                Button {
                    send(.detailsTapped)
                } label: {
                    Label {
                        Text(.detailsButton)
                    } icon: {
                        Image(systemName: "chart.bar.xaxis")
                    }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
                .controlSize(.large)
                .accessibilityIdentifier("detailsButton")
            }
        }
    }

    /// Test from this device, or let others test to it. Locked while a run or a client's test goes on.
    private var modePicker: some View {
        Picker(selection: Binding(get: { store.mode }, set: { send(.modeChanged($0)) })) {
            Text(.modeTest).tag(SpeedTest.Mode.test)
            Text(.modeServe).tag(SpeedTest.Mode.serve)
        } label: {
            Text(.modeLabel)
        }
        .pickerStyle(.segmented)
        .fixedSize()
        .disabled(store.isModeLocked)
        .accessibilityIdentifier("modePicker")
    }

    /// Opens the Pro sheet; gone once Pro is unlocked.
    private var proButton: some View {
        Button {
            send(.proTapped)
        } label: {
            Label {
                Text(.proButton)
            } icon: {
                Image(systemName: "sparkles")
            }
        }
        .accessibilityIdentifier("proButton")
    }

    /// Streams and lengths; free users see them locked. Not during a run: it measures with what it started with.
    private var optionsButton: some View {
        Button {
            send(.optionsTapped)
        } label: {
            Label {
                Text(.optionsButton)
            } icon: {
                Image(systemName: "slider.horizontal.3")
            }
        }
        .disabled(store.isRunning)
        .accessibilityIdentifier("optionsButton")
    }

    private var historyButton: some View {
        Button {
            send(.historyTapped)
        } label: {
            Label {
                Text(.historyButton)
            } icon: {
                Image(systemName: "clock.arrow.circlepath")
            }
        }
        .accessibilityIdentifier("historyButton")
    }

    /// Once per ended run: the result, the reason it stopped, or the error (`announcement`).
    private func announce() {
        guard let announcement = store.announcement else {
            return
        }

        AccessibilityNotification.Announcement(announcement).post()
    }
}

/// Outside the view, so the geometry callback can read it off the main actor.
private enum Layout {
    /// The measurement pane's 340 pt, the servers pane's 280 pt and the divider, with a little to spare.
    static let twoPanesMinimumWidth: CGFloat = 640
}

private extension View {
    @ViewBuilder
    func speedTestListStyle() -> some View {
        #if os(iOS)
            listStyle(.insetGrouped)
        #else
            listStyle(.inset)
        #endif
    }
}

#Preview("Scripted run") {
    SpeedTestView(store: Store(initialState: SpeedTest.State()) {
        SpeedTest()
    })
}
