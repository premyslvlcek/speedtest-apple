//
//  History.swift
//  HistoryFeature
//
//  Created by Premysl Vlcek on 02.10.2026.
//

import ComposableArchitecture
import Foundation
import Persistence
import ProFeature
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
        @Presents public var paywall: Paywall.State?
        @Presents public var details: StreamDetails.State?
        @SharedReader(.isPro) var isPro

        public init() {}

        /// What the list shows: everything with Pro, the newest runs up to the free limit without it. The rest stay
        /// stored, so buying Pro brings them back.
        public var visibleEntries: ArraySlice<HistoryEntry> {
            isPro ? entries[...] : entries.prefix(ProLimits.freeHistoryRuns)
        }

        /// The stored runs the free limit hides.
        public var hiddenCount: Int {
            entries.count - visibleEntries.count
        }
    }

    public enum Action: ViewAction {
        case alert(PresentationAction<Alert>)
        case details(PresentationAction<StreamDetails.Action>)
        case paywall(PresentationAction<Paywall.Action>)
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
            case exportTapped
            case rowTapped(HistoryEntry)
            case unlockTapped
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

            case .alert, .details, .paywall:
                return .none

            case .view(.clearTapped):
                state.alert = .clearAll

                return .none

            case let .view(.deleteTapped(offsets)):
                // Offsets into the rows on screen, which start at the first entry.
                let ids = offsets.map { state.visibleEntries[$0].id }

                return delete(.rows(ids))

            case .view(.doneTapped):
                return .run { _ in
                    await dismiss()
                }

            case .view(.exportTapped):
                // With Pro the view shares the file itself; this is the locked button.
                guard !state.isPro else {
                    return .none
                }

                state.paywall = Paywall.State(reason: .historyExport)

                return .none

            case let .view(.rowTapped(entry)):
                guard entry.hasStreamDetails else {
                    return .none
                }
                guard state.isPro else {
                    state.paywall = Paywall.State(reason: .streamDetails)

                    return .none
                }

                state.details = StreamDetails.State(entry: entry)

                return .none

            case .view(.unlockTapped):
                state.paywall = Paywall.State(reason: .history)

                return .none
            }
        }
        .ifLet(\.$alert, action: \.alert)
        .ifLet(\.$paywall, action: \.paywall) {
            Paywall()
        }
        .ifLet(\.$details, action: \.details) {
            StreamDetails()
        }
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
