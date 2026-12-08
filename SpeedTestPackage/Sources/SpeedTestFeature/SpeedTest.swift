//
//  SpeedTest.swift
//  SpeedTestFeature
//
//  Created by Premysl Vlcek on 01.10.2026.
//

import Combine
import ComposableArchitecture
import Foundation
import HistoryFeature
import ICMP
import Persistence
import ProFeature
import ServersFeature
import SpeedTestKit
import SQLiteData
import SwiftUI

/// The one screen: Start/Stop, the live measurement and the servers. The reducer drives the run itself,
/// one action per step; the dependency clients only do the I/O.
@Reducer
public struct SpeedTest: Sendable {
    @ObservableState
    public struct State: Equatable {
        public var phase: Phase = .idle
        public var location: LocationOutcome?
        public var candidates: IdentifiedArrayOf<Candidate> = []
        public var selection: Selection?
        public var downloadSamples: [ThroughputSample] = []
        public var uploadSamples: [ThroughputSample] = []
        public var download: TransferResult?
        public var upload: TransferResult?
        /// The server's view of each stream, once a transfer has ended; recorded for every run, shown with Pro.
        public var downloadStreams: [StreamStat] = []
        public var uploadStreams: [StreamStat] = []
        public var isUploadUnavailable = false
        /// The public address this run started from, looked up on Start. `nil` until it answers, or if it can't.
        public var clientIP: ClientIP?
        @Presents public var history: History.State?
        @Presents public var paywall: Paywall.State?
        @Presents var options: TestOptionsForm.State?
        @Presents var details: StreamDetails.State?
        /// The Pro user's streams and lengths, synced across devices; `runOptions` decides whether a run uses them.
        @ObservationStateIgnored
        @FetchOne(StoredTestOptions.row) var storedOptions: StoredTestOptions?
        /// The options this run measures with, fixed at Start (`nextRunOptions`).
        var runOptions: TestOptions = .standard
        /// Kept current from the App Store's entitlement while the app runs.
        @Shared(.isPro) public var isPro
        /// The user's iCloud switch; sync runs only with Pro as well.
        @Shared(.syncsWithICloud) var syncsWithICloud
        /// The saved servers and which server the next run measures.
        public var servers = ServerList.State()
        /// The iPhone's sheet of saved servers; iPad and Mac show them in the sidebar.
        var isManagingServers = false
        /// Whether a run measures upload after the download. Off by default: the test is the 15 s download.
        /// Remembered across launches.
        @Shared(.appStorage("measuresUpload")) public var measuresUpload = false
        /// The fallback order, set once every host has answered.
        var order: [Candidate] = []
        /// A run moves to another host once at most; moving to another port of the same server doesn't count.
        var hasChangedHost = false
        /// When the run finished, as its history entry and share card record it.
        var finishedAt: Date?

        public init() {}
    }

    public enum Phase: Sendable, Equatable {
        case idle
        case locating
        case fetchingServers
        case pinging
        case connecting(TransferDirection)
        case downloading
        case uploading
        case finished
        case interrupted(Interruption)
        case failed(SpeedTestError)
    }

    public enum Interruption: Sendable, Equatable {
        case stopped
        case background
        case networkChanged
        case connectionLost
    }

    public struct Selection: Sendable, Equatable {
        public var server: Server
        /// The port of the server's range the transfers use.
        public var port: UInt16
        public var ping: PingResult?
        public var reason: SelectionReason

        public init(server: Server, port: UInt16, ping: PingResult?, reason: SelectionReason) {
            self.server = server
            self.port = port
            self.ping = ping
            self.reason = reason
        }
    }

    public enum Action: ViewAction {
        case clientIPResponse(Result<ClientIP, any Error>)
        case details(PresentationAction<StreamDetails.Action>)
        case history(PresentationAction<History.Action>)
        case located(LocationOutcome)
        case entitlementChanged(Bool)
        /// Pro or the iCloud switch changed (and once at launch): sync starts or stops to match.
        case syncSettingsChanged
        case options(PresentationAction<TestOptionsForm.Action>)
        case paywall(PresentationAction<Paywall.Action>)
        case servers(ServerList.Action)
        case serversLoaded([Server])
        case pinged(host: String, PingResult)
        case sampled(TransferDirection, ThroughputSample)
        case streamsMeasured(TransferDirection, [StreamStat])
        /// A measurement's stream finished (`.success`) or failed.
        case transferResponse(TransferDirection, Result<Void, any Error>)
        case view(View)

        @CasePathable
        public enum View: Sendable {
            case detailsTapped
            case historyTapped
            case manageServersChanged(Bool)
            case openSettingsTapped
            case optionsTapped
            case proTapped
            case retryTapped
            case scenePhaseChanged(ScenePhase)
            case startStopTapped
            /// The screen appeared: follow the Pro entitlement for as long as it's there.
            case task
            case uploadToggled(Bool)
        }
    }

    static let configuration = SpeedTestConfiguration.standard

    /// Whether a run locates the device before it loads the servers. Off: servers are chosen by ping alone, so the
    /// app never asks for location. A server list too long to ping every server (a community list, later) turns it
    /// back on, to ping only the nearest ones.
    let locatesDevice: Bool

    @Dependency(\.clientIPLookup) var clientIPLookup
    @Dependency(\.date.now) var now
    @Dependency(\.historyClient) var historyClient
    @Dependency(\.locator) var locator
    @Dependency(\.openURL) var openURL
    @Dependency(\.pingService) var pingService
    @Dependency(\.purchaseClient) var purchaseClient
    @Dependency(\.cloudSync) var cloudSync
    @Dependency(\.serverCatalog) var serverCatalog
    @Dependency(\.transferMeter) var transferMeter
    @Dependency(\.uuid) var uuid

    public init(locatesDevice: Bool = false) {
        self.locatesDevice = locatesDevice
    }

    public var body: some Reducer<State, Action> {
        Scope(\.servers, action: \.servers) {
            ServerList()
        }
        Reduce { state, action in
            switch action {
            case let .clientIPResponse(.success(clientIP)):
                state.clientIP = clientIP

                return .none

            case .clientIPResponse(.failure):
                // The address is extra information: without it the run goes on and the line stays hidden.
                return .none

            case .details, .history:
                return .none

            case let .located(outcome):
                return located(outcome, state: &state)

            case let .entitlementChanged(isPro):
                state.$isPro.withLock { $0 = isPro }

                return .none

            case .options, .paywall:
                return .none

            case .servers:
                return .none

            case let .serversLoaded(servers):
                return serversFound(servers, state: &state)

            case let .pinged(host, result):
                return pinged(host, result, state: &state)

            case let .sampled(direction, sample):
                state.record(sample, direction)

                return .none

            case let .streamsMeasured(.download, streams):
                state.downloadStreams = streams

                return .none

            case let .streamsMeasured(.upload, streams):
                state.uploadStreams = streams

                return .none

            case .transferResponse(.download, .success):
                return downloadFinished(state: &state)

            case let .transferResponse(.download, .failure(error)):
                return downloadFailed(error, state: &state)

            case .transferResponse(.upload, .success):
                state.finishUpload()

                return saveIfFinished(state: &state)

            case let .transferResponse(.upload, .failure(error)):
                state.uploadFailed(error)

                return saveIfFinished(state: &state)

            case .view(.detailsTapped):
                guard state.isPro else {
                    state.paywall = Paywall.State(reason: .streamDetails)

                    return .none
                }

                state.details = state.streamDetails

                return .none

            case .view(.historyTapped):
                state.history = History.State()

                return .none

            case let .view(.manageServersChanged(isPresented)):
                state.isManagingServers = isPresented

                return .none

            case .view(.optionsTapped):
                state.options = TestOptionsForm.State()

                return .none

            case .view(.proTapped):
                state.paywall = Paywall.State()

                return .none

            case .syncSettingsChanged:
                // Pro is bought in the paywall, restored, refunded or shared by the family; the switch is in Options.
                // Both are watched, so whichever changes, this runs.
                let syncs = state.isPro && state.syncsWithICloud
                return .run { _ in
                    if syncs {
                        await withErrorReporting {
                            try await cloudSync.start()
                        }
                    } else {
                        await cloudSync.stop()
                    }
                }
                .cancellable(id: CloudSyncId(), cancelInFlight: true)

            case .view(.task):
                return .merge(
                    .run { send in
                        for await isPro in purchaseClient.entitlement() {
                            await send(.entitlementChanged(isPro))
                        }
                    }
                    .cancellable(id: EntitlementId(), cancelInFlight: true),
                    .run { [isPro = state.$isPro, syncs = state.$syncsWithICloud] send in
                        let settings = Publishers.CombineLatest(isPro.publisher, syncs.publisher)
                            .removeDuplicates { $0 == $1 }
                        for await _ in settings.values {
                            await send(.syncSettingsChanged)
                        }
                    }
                    .cancellable(id: SyncSettingsId(), cancelInFlight: true)
                )

            case .view(.openSettingsTapped):
                return .run { _ in
                    await openURL(Self.settingsURL)
                }

            case .view(.retryTapped):
                return start(state: &state)

            case let .view(.scenePhaseChanged(scenePhase)):
                return scenePhaseChanged(scenePhase, state: &state)

            case let .view(.uploadToggled(isOn)):
                guard !state.isRunning else {
                    return .none
                }

                state.$measuresUpload.withLock { $0 = isOn }

                return .none

            case .view(.startStopTapped):
                guard state.isRunning else {
                    return start(state: &state)
                }

                state.interrupt(.stopped)

                return .cancel(id: SpeedTestId())
            }
        }
        .ifLet(\.$history, action: \.history) {
            History()
        }
        .ifLet(\.$paywall, action: \.paywall) {
            Paywall()
        }
        .ifLet(\.$options, action: \.options) {
            TestOptionsForm()
        }
        .ifLet(\.$details, action: \.details) {
            StreamDetails()
        }
    }
}

/// Every effect of a run: Stop and the background cancel them all at once.
struct SpeedTestId: Hashable, Sendable {}

/// The address lookup that starts with each run. Not one of the run's effects: Stop lets it finish.
struct ClientIPId: Hashable, Sendable {}

/// Following the Pro entitlement, for as long as the screen is there.
struct EntitlementId: Hashable, Sendable {}

/// Watching Pro and the iCloud switch, for as long as the screen is there.
struct SyncSettingsId: Hashable, Sendable {}

/// Starting or stopping sync: a newer decision replaces one still in flight.
struct CloudSyncId: Hashable, Sendable {}

extension SpeedTest {
    /// The app's own settings page on iOS; the Location Services privacy pane on macOS.
    static let settingsURL: URL = {
        #if os(iOS)
            // The value of `UIApplication.openSettingsURLString`, which is main-actor isolated.
            let string = "app-settings:"
        #else
            let string = "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices"
        #endif
        guard let url = URL(string: string) else {
            preconditionFailure("The settings URL is a constant")
        }
        return url
    }()
}
