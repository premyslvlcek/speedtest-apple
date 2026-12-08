//
//  TestOptionsForm.swift
//  SpeedTestFeature
//
//  Created by Premysl Vlcek on 07.12.2026.
//

import ComposableArchitecture
import Foundation
import ProFeature
import SpeedTestKit

/// The Options sheet: streams, the length of each direction, and iCloud sync. Pro sets them; the free version shows the
/// standard ones, locked, with a way to unlock them.
@Reducer
public struct TestOptionsForm: Sendable {
    @ObservableState
    public struct State: Equatable {
        @Shared(.testOptions) var options
        @SharedReader(.isPro) var isPro
        @Shared(.syncsWithICloud) var syncsWithICloud
        @Presents var paywall: Paywall.State?

        public init() {}

        /// What the sheet shows, and what the next run uses: the stored options with Pro, the standard ones without.
        var current: TestOptions {
            isPro ? options.clamped : .standard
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
            case unlockTapped
            case uploadSecondsChanged(Int)
        }
    }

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

    /// Only Pro changes the options, and only within their ranges.
    private func change(state: inout State, _ edit: (inout TestOptions) -> Void) -> Effect<Action> {
        guard state.isPro else {
            return .none
        }

        state.$options.withLock { options in
            edit(&options)
            options = options.clamped
        }

        return .none
    }
}

public extension SharedKey where Self == AppStorageKey<Bool>.Default {
    /// Whether the user wants iCloud sync. On by default: buying Pro turns sync on unless the user turned it off.
    static var syncsWithICloud: Self {
        Self[.appStorage("syncsWithICloud"), default: true]
    }
}

public extension SharedKey where Self == FileStorageKey<TestOptions>.Default {
    /// The Pro user's test options, kept across launches. A free run ignores them.
    static var testOptions: Self {
        Self[.fileStorage(.applicationSupportDirectory.appending(component: "test-options.json")), default: .standard]
    }
}
