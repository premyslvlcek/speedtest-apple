//
//  SpeedTest.swift
//  LopecastFeature
//
//  Created by Premysl Vlcek on 01.10.2026.
//

import Combine
import ComposableArchitecture
import Foundation
import HistoryFeature
import ICMP
import LopecastKit
import Persistence
import ProFeature
import ServeFeature
import ServersFeature
import SQLiteData
import SwiftUI

/// The one screen: Start/Stop, the live measurement and the servers. The reducer drives the run itself,
/// one action per step; the dependency clients only do the I/O.
@Reducer
public struct SpeedTest: Sendable {
    @ObservableState
    public struct State: Equatable {
        public var phase: Phase = .idle
        public var candidates: IdentifiedArrayOf<Candidate> = []
        public var selection: Selection?
        public var downloadSamples: [ThroughputSample] = []
        public var uploadSamples: [ThroughputSample] = []
        /// The pings while each transfer ran, from its first byte; empty when the server didn't answer the idle ping.
        public var downloadPings: [PingReply] = []
        public var uploadPings: [PingReply] = []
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
        /// Whether a Pro run measures UDP jitter and loss after its transfers (Pro). Remembered across launches.
        @Shared(.appStorage("measuresUDP")) public var measuresUDP = false
        /// Whether this run measures UDP: the switch and Pro, fixed at Start.
        var runsUDP = false
        /// Each UDP direction's outcome, once it has ended; `nil` before, and for upload when it isn't measured.
        public var udpDownload: UDPOutcome?
        public var udpUpload: UDPOutcome?
        /// The loss over each stretch, for the graph: a download's every 0.5 s as it runs, an upload's per second at
        /// its end.
        public var udpDownloadIntervals: [UDPLossInterval] = []
        public var udpUploadIntervals: [UDPLossInterval] = []
        /// The fallback order, set once every host has answered.
        var order: [Candidate] = []
        /// A run moves to another host once at most; moving to another port of the same server doesn't count.
        var hasChangedHost = false
        /// When the run finished, as its history entry and share card record it.
        var finishedAt: Date?
        /// What the graph shows once the run has ended; the download until the user switches.
        var chartKind: ChartKind = .download
        /// Test from this device, or serve tests to others (Pro). Starts on Test at every launch.
        public var mode: Mode = .test
        public var serve = Serve.State()

        public init() {}
    }

    /// The graph's switch on an ended run: either transfer's speed, the ping under load (Pro), or the UDP loss.
    public enum ChartKind: Sendable, Hashable {
        case download
        case upload
        case ping
        case udp
    }

    /// How a UDP direction ended. It never fails the run.
    public enum UDPOutcome: Sendable, Equatable {
        case measured(UDPResult)
        case failed(UDPFailure)
    }

    /// The switch at the top of the screen.
    public enum Mode: Sendable, Equatable, CaseIterable {
        case test
        case serve
    }

    public enum Phase: Sendable, Equatable {
        case idle
        case fetchingServers
        case pinging
        case connecting(TransferDirection)
        case downloading
        case uploading
        /// After the transfers, a Pro run's UDP test in one direction, from its start to its result.
        case measuringUDP(TransferDirection)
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
        case entitlementChanged(Bool)
        /// Pro or the iCloud switch changed (and once at launch): sync starts or stops to match.
        case syncSettingsChanged
        case options(PresentationAction<TestOptionsForm.Action>)
        case paywall(PresentationAction<Paywall.Action>)
        /// Shortcuts' "Run Speed Test".
        case runRequested
        case serve(Serve.Action)
        case servers(ServerList.Action)
        case serversLoaded([Server])
        case pinged(host: String, PingResult)
        case loadedPinged(TransferDirection, PingReply)
        case sampled(TransferDirection, ThroughputSample)
        case streamsMeasured(TransferDirection, [StreamStat])
        /// A measurement's stream finished (`.success`) or failed.
        case transferResponse(TransferDirection, Result<Void, any Error>)
        case udpMeasured(TransferDirection, UDPMeterEvent)
        /// A UDP direction's stream finished (`.success`) or failed.
        case udpResponse(TransferDirection, Result<Void, any Error>)
        case view(View)

        @CasePathable
        public enum View: Sendable {
            case chartKindChanged(ChartKind)
            case detailsTapped
            case historyTapped
            case manageServersChanged(Bool)
            case modeChanged(Mode)
            case optionsTapped
            case proTapped
            case retryTapped
            case scenePhaseChanged(ScenePhase)
            case startStopTapped
            /// The screen appeared: follow the Pro entitlement for as long as it's there.
            case task
            case udpToggled(Bool)
            case uploadToggled(Bool)
        }
    }

    static let configuration = SpeedTestConfiguration.standard

    @Dependency(\.clientIPLookup) var clientIPLookup
    @Dependency(\.date.now) var now
    @Dependency(\.historyClient) var historyClient
    @Dependency(\.pingService) var pingService
    @Dependency(\.purchaseClient) var purchaseClient
    @Dependency(\.cloudSync) var cloudSync
    @Dependency(\.serverCatalog) var serverCatalog
    @Dependency(\.transferMeter) var transferMeter
    @Dependency(\.udpMeter) var udpMeter
    @Dependency(\.uuid) var uuid

    public init() {}

    public var body: some Reducer<State, Action> {
        Scope(\.servers, action: \.servers) {
            ServerList()
        }
        Scope(\.serve, action: \.serve) {
            Serve()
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

            case let .entitlementChanged(isPro):
                state.$isPro.withLock { $0 = isPro }

                return .none

            case .options, .paywall:
                return .none

            case .serve(.view(.unlockTapped)):
                state.paywall = Paywall.State(reason: .serving)

                return .none

            case .serve, .servers:
                return .none

            case let .serversLoaded(servers):
                return serversFound(servers, state: &state)

            case let .pinged(host, result):
                return pinged(host, result, state: &state)

            case let .sampled(direction, sample):
                let isFirstByte = state.phase == .connecting(direction)
                state.record(sample, direction)
                guard isFirstByte else {
                    return .none
                }

                return pingUnderLoad(direction, state: state)

            case let .loadedPinged(direction, sample):
                guard state.recordLoadedPing(sample, direction) else {
                    // The transfer has ended. Its cancel can come before the pings have started (a transfer that
                    // ends right after its first byte), so a reply after the end stops them too.
                    return .cancel(id: LoadedPingId(direction: direction))
                }

                return .none

            case let .streamsMeasured(.download, streams):
                state.downloadStreams = streams

                return .none

            case let .streamsMeasured(.upload, streams):
                state.uploadStreams = streams

                return .none

            case .transferResponse(.download, .success):
                return .merge(.cancel(id: LoadedPingId(direction: .download)), downloadFinished(state: &state))

            case let .transferResponse(.download, .failure(error)):
                return .merge(.cancel(id: LoadedPingId(direction: .download)), downloadFailed(error, state: &state))

            case .transferResponse(.upload, .success):
                state.finishUpload()

                return .merge(.cancel(id: LoadedPingId(direction: .upload)), transfersFinished(state: &state))

            case let .transferResponse(.upload, .failure(error)):
                state.uploadFailed(error)

                return .merge(.cancel(id: LoadedPingId(direction: .upload)), transfersFinished(state: &state))

            case let .udpMeasured(direction, event):
                state.record(event, direction)

                return .none

            case let .udpResponse(direction, .success):
                return udpFinished(direction, state: &state)

            case let .udpResponse(direction, .failure(error)):
                guard let failure = UDPFailure.mapping(error) else {
                    return .none
                }

                state.setUDP(.failed(failure), direction)
                // A server that doesn't answer UDP one way won't the other: the run doesn't wait for it again.
                if failure == .blocked, direction == .download, state.measuresUpload {
                    state.udpUpload = .failed(.blocked)
                    state.phase = .finished

                    return saveIfFinished(state: &state)
                }

                return udpFinished(direction, state: &state)

            case let .view(.chartKindChanged(kind)):
                guard kind != .ping && kind != .udp || state.isPro else {
                    state.paywall = Paywall.State(reason: .pingGraph)

                    return .none
                }

                state.chartKind = kind

                return .none

            case .view(.detailsTapped):
                guard state.isPro else {
                    state.paywall = Paywall.State(reason: .streamDetails)

                    return .none
                }

                state.details = state.streamDetails

                return .none

            case .view(.historyTapped):
                state.history = History.State(kind: state.mode == .serve ? .served : .tests)

                return .none

            case let .view(.manageServersChanged(isPresented)):
                state.isManagingServers = isPresented

                return .none

            case .runRequested:
                // As Start, from the Test screen; a run or a client's test going on is left alone.
                guard !state.isModeLocked else {
                    return .none
                }

                state.mode = .test
                return start(state: &state)

            case let .view(.modeChanged(mode)):
                // Neither a run nor a client's test is cut off by the switch: it's locked while one goes on.
                guard !state.isModeLocked else {
                    return .none
                }

                state.mode = mode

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

            case .view(.retryTapped):
                return start(state: &state)

            case let .view(.scenePhaseChanged(scenePhase)):
                return scenePhaseChanged(scenePhase, state: &state)

            case let .view(.udpToggled(isOn)):
                guard !state.isRunning else {
                    return .none
                }
                guard state.isPro else {
                    state.paywall = Paywall.State(reason: .udp)

                    return .none
                }

                state.$measuresUDP.withLock { $0 = isOn }

                return .none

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

                return stop(.stopped, state: &state)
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

/// The pings while a transfer runs: they end with the transfer, and with the run's other effects on Stop. One per
/// direction, so a late reply from the download can't stop the upload's pings.
struct LoadedPingId: Hashable, Sendable {
    let direction: TransferDirection
}

/// The address lookup that starts with each run. Not one of the run's effects: Stop lets it finish.
struct ClientIPId: Hashable, Sendable {}

/// Following the Pro entitlement, for as long as the screen is there.
struct EntitlementId: Hashable, Sendable {}

/// Watching Pro and the iCloud switch, for as long as the screen is there.
struct SyncSettingsId: Hashable, Sendable {}

/// Starting or stopping sync: a newer decision replaces one still in flight.
struct CloudSyncId: Hashable, Sendable {}
