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

/// The saved servers and the choice between them and Automatic: the sidebar on iPad and Mac, the menu and the
/// manage sheet on iPhone. Rows live in the database; the list observes them.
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

        public init() {}

        /// A choice whose server is gone counts as Automatic.
        public var choice: ServerChoice {
            let choice = ServerChoice(storedID: chosenServerID)
            guard case let .saved(id) = choice, servers.contains(where: { $0.id == id }) else {
                return .automatic
            }

            return choice
        }

        /// The saved server the next run measures, or `nil` for Automatic.
        public var chosenServer: Server? {
            guard case let .saved(id) = choice, let saved = servers.first(where: { $0.id == id }) else {
                return nil
            }

            return Server(saved: saved)
        }

        /// What the picker shows as its value.
        public var choiceName: String? {
            guard case let .saved(id) = choice else {
                return nil
            }

            return servers.first { $0.id == id }?.name
        }
    }

    public enum Action: ViewAction {
        case form(PresentationAction<ServerForm.Action>)
        case paywall(PresentationAction<Paywall.Action>)
        case view(View)

        @CasePathable
        public enum View: Sendable {
            case addTapped
            case chosen(ServerChoice)
            case deleteTapped(SavedServer.ID)
            case editTapped(SavedServer)
        }
    }

    @Dependency(\.defaultDatabase) var database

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

            case let .view(.chosen(choice)):
                state.$chosenServerID.withLock { $0 = choice.storedID }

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
            }
        }
        .ifLet(\.$form, action: \.form) {
            ServerForm()
        }
        .ifLet(\.$paywall, action: \.paywall) {
            Paywall()
        }
    }
}
