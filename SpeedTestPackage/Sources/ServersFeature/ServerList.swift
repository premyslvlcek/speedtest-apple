//
//  ServerList.swift
//  ServersFeature
//
//  Created by Premysl Vlcek on 02.12.2026.
//

import ComposableArchitecture
import Foundation
import Persistence
import ProFeature
import SpeedTestKit
import SQLiteData

/// The saved servers, the nearby devices, and the choice between them and Automatic: the sidebar on iPad and Mac,
/// the menu and the manage sheet on iPhone. Saved rows live in the database, which the list observes; nearby devices
/// come and go with `NearbyBrowser`.
@Reducer
public struct ServerList: Sendable {
    @ObservableState
    public struct State: Equatable {
        @ObservationStateIgnored
        @FetchAll(SavedServer.order { $0.name.collate(.nocase) }) public var servers: [SavedServer]
        @Shared(.chosenServerID) var chosenServerID
        @Presents public var form: ServerForm.State?
        /// Opened by + once the free version's saved servers are used up.
        @Presents public var paywall: Paywall.State?
        @SharedReader(.isPro) var isPro
        @Shared(.findsNearby) var findsNearby = false
        /// The devices found on the local network, sorted by name.
        public var nearby: [NearbyServer] = []
        public var nearbyStatus = NearbyStatus.idle
        /// The nearby device picked, by name; it counts while the device is found.
        var nearbyChoice: String?

        public init() {}

        /// A choice whose server is gone counts as Automatic.
        public var choice: ServerChoice {
            if let name = nearbyChoice, nearby.contains(where: { $0.name == name }) {
                return .nearby(name)
            }

            let choice = ServerChoice(storedID: chosenServerID)
            guard case let .saved(id) = choice, servers.contains(where: { $0.id == id }) else {
                return .automatic
            }

            return choice
        }

        /// The saved server or nearby device the next run measures, or `nil` for Automatic.
        public var chosenServer: Server? {
            switch choice {
            case .automatic:
                nil

            case let .saved(id):
                servers.first { $0.id == id }.flatMap(Server.init(saved:))

            case let .nearby(name):
                nearby.first { $0.name == name }.map(Server.init(nearby:))
            }
        }

        /// What the picker shows as its value.
        public var choiceName: String? {
            switch choice {
            case .automatic:
                nil

            case let .saved(id):
                servers.first { $0.id == id }?.name

            case let .nearby(name):
                name
            }
        }
    }

    /// Looking for nearby devices.
    public enum NearbyStatus: Sendable, Equatable {
        /// Not looking: the user hasn't asked to, or the list isn't on screen.
        case idle
        case searching
        /// The local network isn't allowed; Settings can allow it.
        case denied
    }

    public enum Action: ViewAction {
        case form(PresentationAction<ServerForm.Action>)
        case nearbyFound([NearbyServer])
        case nearbyResponse(Result<Void, any Error>)
        case paywall(PresentationAction<Paywall.Action>)
        case view(View)

        @CasePathable
        public enum View: Sendable {
            case addTapped
            case chosen(ServerChoice)
            case deleteTapped(SavedServer.ID)
            case editTapped(SavedServer)
            /// Starts looking for nearby devices, now and whenever the list is on screen from then on.
            case findNearbyTapped
            /// The list is on screen: look for nearby devices, if the user has asked to, for as long as it is.
            case task
        }
    }

    @Dependency(\.defaultDatabase) var database
    @Dependency(\.nearbyBrowser) var nearbyBrowser

    public init() {}

    public var body: some Reducer<State, Action> {
        Reduce { state, action in
            switch action {
            case .form, .paywall:
                return .none

            case .view(.addTapped):
                guard state.isPro || state.servers.count < ProLimits.freeSavedServers else {
                    state.paywall = Paywall.State(reason: .savedServers)

                    return .none
                }

                state.form = ServerForm.State()

                return .none

            case let .nearbyFound(servers):
                state.nearby = servers

                return .none

            case let .nearbyResponse(result):
                // Ends only by failing: the browser runs until the list goes, and then nothing is listening.
                if case let .failure(error) = result, error as? NearbyError == .localNetworkDenied {
                    state.nearbyStatus = .denied
                } else {
                    state.nearbyStatus = .idle
                }
                state.nearby = []

                return .none

            case let .view(.chosen(choice)):
                state.$chosenServerID.withLock { $0 = choice.storedID }
                if case let .nearby(name) = choice {
                    state.nearbyChoice = name
                } else {
                    state.nearbyChoice = nil
                }

                return .none

            case let .view(.deleteTapped(id)):
                if state.choice == .saved(id) {
                    state.$chosenServerID.withLock { $0 = nil }
                }

                return .run { _ in
                    await withErrorReporting {
                        try await database.write { db in
                            try SavedServer.find(id).delete().execute(db)
                        }
                    }
                }

            case let .view(.editTapped(server)):
                state.form = ServerForm.State(editing: server)

                return .none

            case .view(.findNearbyTapped):
                state.$findsNearby.withLock { $0 = true }

                return browseNearby(state: &state)

            case .view(.task):
                guard state.findsNearby else {
                    return .none
                }

                return browseNearby(state: &state)
            }
        }
        .ifLet(\.$form, action: \.form) {
            ServerForm()
        }
        .ifLet(\.$paywall, action: \.paywall) {
            Paywall()
        }
    }

    /// Until the iteration ends: when the list leaves the screen, or the browser fails.
    private func browseNearby(state: inout State) -> Effect<Action> {
        state.nearbyStatus = .searching

        return .run { send in
            await send(.nearbyResponse(Result {
                for try await servers in nearbyBrowser.browse() {
                    await send(.nearbyFound(servers))
                }
            }))
        }
        .cancellable(id: NearbyId(), cancelInFlight: true)
    }
}

/// Looking for nearby devices, for as long as the list is on screen.
struct NearbyId: Hashable, Sendable {}
