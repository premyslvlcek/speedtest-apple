//
//  History.swift
//  HistoryFeature
//
//  Created by Premysl Vlcek on 02.10.2026.
//

import ComposableArchitecture
import Foundation
import Persistence
import SQLiteData

/// Past results, newest first, from the database. The speed-test feature adds to it; this one lists and deletes,
/// and neither knows the other's state.
@Reducer
public struct History: Sendable {
    @ObservableState
    public struct State: Equatable {
        @ObservationStateIgnored
        @FetchAll(HistoryEntry.order { $0.date.desc() }) public var entries: [HistoryEntry]
        @Presents public var alert: AlertState<Action.Alert>?

        public init() {}
    }

    public enum Action: ViewAction {
        case alert(PresentationAction<Alert>)
        case view(View)

        @CasePathable
        public enum Alert: Sendable, Equatable {
            case clearAll
        }

        @CasePathable
        public enum View: Sendable {
            case clearTapped
            case deleteTapped(IndexSet)
            case doneTapped
        }
    }

    @Dependency(\.defaultDatabase) var database
    @Dependency(\.dismiss) var dismiss

    public init() {}

    public var body: some Reducer<State, Action> {
        Reduce { state, action in
            switch action {
            case .alert(.presented(.clearAll)):
                return delete(.all)

            case .alert:
                return .none

            case .view(.clearTapped):
                state.alert = .clearAll

                return .none

            case let .view(.deleteTapped(offsets)):
                let ids = offsets.map { state.entries[$0].id }

                return delete(.rows(ids))

            case .view(.doneTapped):
                return .run { _ in
                    await dismiss()
                }
            }
        }
        .ifLet(\.$alert, action: \.alert)
    }

    private enum Deletion: Sendable {
        case all
        case rows([HistoryEntry.ID])
    }

    /// The list follows the table, so a delete only writes.
    private func delete(_ deletion: Deletion) -> Effect<Action> {
        .run { _ in
            await withErrorReporting {
                try await database.write { db in
                    switch deletion {
                    case .all:
                        try HistoryEntry.delete().execute(db)

                    case let .rows(ids):
                        try HistoryEntry.where { $0.id.in(ids) }.delete().execute(db)
                    }
                }
            }
        }
    }
}

/// An alert, not a confirmation dialog: one irreversible action, laid out full width at any text size, and not
/// a popover pointing at whatever the dialog was attached to.
extension AlertState where Action == History.Action.Alert {
    static let clearAll = AlertState {
        TextState(.historyClearTitle)
    } actions: {
        ButtonState(role: .cancel) {
            TextState(.historyCancel)
        }
        ButtonState(role: .destructive, action: .clearAll) {
            TextState(.historyClearConfirm)
        }
    } message: {
        TextState(.historyClearMessage)
    }
}
