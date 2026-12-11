//
//  Serve.swift
//  ServeFeature
//
//  Created by Premysl Vlcek on 11.12.2026.
//

import ComposableArchitecture
import Foundation
import HistoryFeature
import Persistence
import ProFeature
import SpeedTestKit
import SwiftUI

/// The Serve screen: this device as an iperf3 server (Pro). It listens while the screen is on and the app is in the
/// foreground, shows the addresses to test against, and follows each client's test.
@Reducer
public struct Serve: Sendable {
    @ObservableState
    public struct State: Equatable {
        public var status: Status = .idle
        /// This device's addresses, read when serving starts.
        var addresses: [String] = []
        /// The test running now.
        public var test: RunningTest?
        /// How the last test ended.
        var lastTest: LastTest?
        /// The port field while it's edited.
        var portText = ""
        /// Per device, not synced: a port taken by another app, or a firewall rule, is this device's.
        @Shared(.appStorage("servePort")) var port = 5201
        @Shared(.isPro) var isPro
        /// The screen is showing: serving runs only then, and only in the foreground.
        var isVisible = false
        var isInForeground = true

        public init() {}

        /// Serving runs, or is starting.
        var isServing: Bool {
            switch status {
            case .listening, .starting:
                true

            case .failed, .idle:
                false
            }
        }
    }

    public enum Status: Sendable, Equatable {
        case idle
        case starting
        case listening(port: UInt16)
        case failed(ServeError)
    }

    public struct RunningTest: Sendable, Equatable {
        public var info: ServedTestInfo
        var received: [ThroughputSample] = []
        var sent: [ThroughputSample] = []

        public init(info: ServedTestInfo) {
            self.info = info
        }
    }

    enum LastTest: Sendable, Equatable {
        case finished(ServedTestResult)
        case ended(peer: String, ServedTestEnd)
    }

    public enum Action: ViewAction {
        case event(ServeEvent)
        case proChanged(Bool)
        /// The serving stream ended: cancelled (`.success`), or failed.
        case serveResponse(Result<Void, any Error>)
        case view(View)

        @CasePathable
        public enum View: Sendable {
            case disappeared
            case portChanged(String)
            case portSubmitted
            case retryTapped
            case scenePhaseChanged(ScenePhase)
            /// The screen appeared: serve, with Pro, for as long as it's there.
            case task
            /// Opens the Pro sheet; the parent presents it.
            case unlockTapped
        }
    }

    @Dependency(\.date.now) var now
    @Dependency(\.historyClient) var historyClient
    @Dependency(\.serveService) var serveService
    @Dependency(\.uuid) var uuid

    public init() {}

    public var body: some Reducer<State, Action> {
        Reduce { state, action in
            switch action {
            case let .event(event):
                state.apply(event)
                // A test that ran to its end goes into History; one that ended early has nothing worth keeping.
                guard case let .testFinished(result) = event, result.receivedMbps != nil || result.sentMbps != nil
                else {
                    return .none
                }

                let entry = HistoryEntry(id: uuid(), recordedAt: now, served: result)
                return .run { _ in
                    historyClient.save(entry)
                }

            case let .proChanged(isPro):
                guard isPro else {
                    return stop(state: &state)
                }

                return startIfPossible(state: &state)

            case .serveResponse(.success):
                state.status = .idle
                state.test = nil

                return .none

            case let .serveResponse(.failure(error)):
                state.status = .failed(error as? ServeError ?? .stopped)
                state.test = nil

                return .none

            case .view(.disappeared):
                state.isVisible = false

                return .merge(stop(state: &state), .cancel(id: ProWatchId()))

            case let .view(.portChanged(text)):
                state.portText = text

                return .none

            case .view(.portSubmitted):
                guard let port = Self.port(from: state.portText) else {
                    state.portText = String(state.port)

                    return .none
                }
                guard port != state.port else {
                    return .none
                }

                state.$port.withLock { $0 = port }
                state.portText = String(port)
                // Serving, or failed (another app on the old port): start again on the new one.
                guard state.status != .idle else {
                    return .none
                }

                return start(state: &state)

            case .view(.retryTapped):
                return startIfPossible(state: &state)

            case .view(.scenePhaseChanged(.background)):
                state.isInForeground = false

                return stop(state: &state)

            case .view(.scenePhaseChanged(.active)):
                state.isInForeground = true

                return startIfPossible(state: &state)

            case .view(.scenePhaseChanged):
                return .none

            case .view(.task):
                state.isVisible = true
                state.portText = String(state.port)

                return .run { [isPro = state.$isPro] send in
                    for await isPro in isPro.publisher.values {
                        await send(.proChanged(isPro))
                    }
                }
                .cancellable(id: ProWatchId(), cancelInFlight: true)

            case .view(.unlockTapped):
                return .none
            }
        }
    }

    /// A port typed in the field, if it's one: 1–65535, digits only.
    static func port(from text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.allSatisfy(\.isASCII), let port = Int(trimmed), (1 ... 65535).contains(port)
        else {
            return nil
        }

        return port
    }
}

private extension Serve {
    /// Serves when it can: with Pro, on screen, in the foreground, and not serving already.
    func startIfPossible(state: inout State) -> Effect<Action> {
        guard state.isPro, state.isVisible, state.isInForeground, !state.isServing else {
            return .none
        }

        return start(state: &state)
    }

    /// Starts serving on the saved port, ending what ran before.
    func start(state: inout State) -> Effect<Action> {
        state.status = .starting
        state.test = nil
        state.addresses = serveService.localAddresses()
        return .run { [port = UInt16(state.port)] send in
            await send(.serveResponse(Result {
                for try await event in serveService.serve(port) {
                    await send(.event(event))
                }
            }))
        }
        .cancellable(id: ServeId(), cancelInFlight: true)
    }

    /// Stops serving; a running test ends and its client is told.
    func stop(state: inout State) -> Effect<Action> {
        state.status = .idle
        state.test = nil

        return .cancel(id: ServeId())
    }
}

private extension Serve.State {
    mutating func apply(_ event: ServeEvent) {
        switch event {
        case let .listening(port):
            status = .listening(port: port)

        case let .testStarted(info):
            test = Serve.RunningTest(info: info)

        case let .sample(.received, sample):
            test?.received.append(sample)

        case let .sample(.sent, sample):
            test?.sent.append(sample)

        case let .testFinished(result):
            test = nil
            lastTest = .finished(result)

        case let .testEnded(peer, end):
            test = nil
            lastTest = .ended(peer: peer, end)

        case .refusedBusy:
            break
        }
    }
}

/// Serving, for as long as the screen is on and the app in the foreground.
struct ServeId: Hashable, Sendable {}

/// Following Pro, for as long as the screen is on.
struct ProWatchId: Hashable, Sendable {}
