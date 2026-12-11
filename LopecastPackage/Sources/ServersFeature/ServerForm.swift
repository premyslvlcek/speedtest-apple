//
//  ServerForm.swift
//  ServersFeature
//
//  Created by Premysl Vlcek on 02.12.2026.
//

import ComposableArchitecture
import Foundation
import Persistence
import SQLiteData

/// Adds a saved server, or edits one. Save writes the row and closes the sheet.
@Reducer
public struct ServerForm: Sendable {
    @ObservableState
    public struct State: Equatable {
        /// `nil` while adding.
        let id: SavedServer.ID?
        var fields: ServerFields

        var isNew: Bool {
            id == nil
        }

        /// Shown under the fields; a missing host isn't, the empty field says it.
        var problem: ServerFields.Problem? {
            guard case let .failure(problem) = fields.validated, problem != .hostMissing else {
                return nil
            }

            return problem
        }

        var canSave: Bool {
            if case .success = fields.validated {
                return true
            }

            return false
        }

        /// A new server, on iperf3's default port.
        public init() {
            id = nil
            fields = ServerFields(name: "", host: "", port: String(ServerFields.defaultPort))
        }

        public init(editing server: SavedServer) {
            id = server.id
            fields = ServerFields(name: server.name, host: server.host, port: String(server.port))
        }
    }

    public enum Action: BindableAction, ViewAction {
        case binding(BindingAction<State>)
        case view(View)

        @CasePathable
        public enum View: Sendable {
            case cancelTapped
            case saveTapped
        }
    }

    @Dependency(\.defaultDatabase) var database
    @Dependency(\.dismiss) var dismiss
    @Dependency(\.uuid) var uuid

    public init() {}

    public var body: some Reducer<State, Action> {
        BindingReducer()
        Reduce { state, action in
            switch action {
            case .binding:
                return .none

            case .view(.cancelTapped):
                return .run { _ in
                    await dismiss()
                }

            case .view(.saveTapped):
                guard case let .success(valid) = state.fields.validated else {
                    return .none
                }

                let server = SavedServer(id: state.id ?? uuid(), name: valid.name, host: valid.host, port: valid.port)

                return .run { _ in
                    await withErrorReporting {
                        try await database.write { db in
                            try SavedServer.upsert { server }.execute(db)
                        }
                    }
                    await dismiss()
                }
            }
        }
    }
}
