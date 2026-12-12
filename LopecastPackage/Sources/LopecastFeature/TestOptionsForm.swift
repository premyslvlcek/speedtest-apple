//
//  TestOptionsForm.swift
//  LopecastFeature
//
//  Created by Premysl Vlcek on 07.12.2026.
//

import ComposableArchitecture
import Foundation
import LopecastKit
import Persistence
import ProFeature
import SQLiteData

/// The Options sheet: streams, the length of each direction, and iCloud sync. Pro sets them; the free version shows the
/// standard ones, locked, with a way to unlock them.
@Reducer
public struct TestOptionsForm: Sendable {
    @ObservableState
    public struct State: Equatable {
        /// The stored options, synced across the user's devices; none until they're first changed.
        @ObservationStateIgnored
        @FetchOne(StoredTestOptions.row) var stored: StoredTestOptions?
        @SharedReader(.isPro) var isPro
        @Shared(.syncsWithICloud) var syncsWithICloud
        @Presents var paywall: Paywall.State?

        public init() {}

        /// The stored options, or the standard ones if there are none yet.
        var options: TestOptions {
            stored?.options ?? .standard
        }

        /// What the sheet shows, and what the next run uses: the stored options with Pro, the standard ones without.
        var current: TestOptions {
            isPro ? options : .standard
        }
    }

    public enum Action: ViewAction {
        case paywall(PresentationAction<Paywall.Action>)
        case view(View)

        @CasePathable
        public enum View: Sendable {
            case doneTapped
            case downloadSecondsChanged(Int)
            case resetTapped
            case streamsChanged(Int)
            case syncToggled(Bool)
            case udpMbpsChanged(Int)
            case unlockTapped
            case uploadSecondsChanged(Int)
        }
    }

    @Dependency(\.defaultDatabase) var database
    @Dependency(\.dismiss) var dismiss

    public init() {}

    public var body: some Reducer<State, Action> {
        Reduce { state, action in
            switch action {
            case .paywall:
                return .none

            case .view(.doneTapped):
                return .run { _ in
                    await dismiss()
                }

            case let .view(.downloadSecondsChanged(seconds)):
                return change(state: &state) { $0.downloadSeconds = seconds }

            case .view(.resetTapped):
                return change(state: &state) { $0 = .standard }

            case let .view(.streamsChanged(streams)):
                return change(state: &state) { $0.streams = streams }

            case let .view(.syncToggled(isOn)):
                guard state.isPro else {
                    return .none
                }

                // The app watches the switch and starts or stops sync itself.
                state.$syncsWithICloud.withLock { $0 = isOn }

                return .none

            case let .view(.udpMbpsChanged(mbps)):
                return change(state: &state) { $0.udpMbps = mbps }

            case .view(.unlockTapped):
                state.paywall = Paywall.State(reason: .testOptions)

                return .none

            case let .view(.uploadSecondsChanged(seconds)):
                return change(state: &state) { $0.uploadSeconds = seconds }
            }
        }
        .ifLet(\.$paywall, action: \.paywall) {
            Paywall()
        }
    }

    /// Only Pro changes the options, and only within their ranges. The sheet follows the database, so a change only
    /// writes; sync carries it to the user's other devices. Each change reads the row in the same transaction, so two
    /// quick taps build on each other even before the sheet shows the first.
    private func change(
        state: inout State,
        _ edit: @escaping @Sendable (inout TestOptions) -> Void
    ) -> Effect<Action> {
        guard state.isPro else {
            return .none
        }

        return .run { _ in
            await withErrorReporting {
                try await database.write { db in
                    var options = try StoredTestOptions.row.fetchOne(db)?.options ?? .standard
                    edit(&options)
                    try StoredTestOptions.upsert { StoredTestOptions(options.clamped) }.execute(db)
                }
            }
        }
    }
}

public extension SharedKey where Self == AppStorageKey<Bool>.Default {
    /// Whether the user wants iCloud sync. On by default: buying Pro turns sync on unless the user turned it off.
    static var syncsWithICloud: Self {
        Self[.appStorage("syncsWithICloud"), default: true]
    }
}
