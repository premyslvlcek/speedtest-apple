//
//  Paywall.swift
//  ProFeature
//
//  Created by Premysl Vlcek on 02.12.2026.
//

import ComposableArchitecture
import Foundation

/// The Pro sheet: what Pro adds, the price, Buy and Restore. It closes once Pro is unlocked.
@Reducer
public struct Paywall: Sendable {
    @ObservableState
    public struct State: Equatable {
        /// The free limit that opened the sheet, if one did: said first, above what Pro adds.
        var reason: Reason?
        /// `nil` until the App Store answers, or if it can't.
        var product: ProProduct?
        var isLoadingProduct = true
        /// A purchase or a restore in flight: both buttons wait.
        var isBusy = false
        var message: Message?
        @Shared(.isPro) var isPro

        public init(reason: Reason? = nil) {
            self.reason = reason
        }
    }

    /// The free limit the user ran into.
    public enum Reason: Equatable, Sendable {
        case savedServers
        case history
        case testOptions
        case streamDetails
        case historyExport
        case serving
        case pingGraph
        case udp
    }

    /// One line under the buttons; none of them needs an alert.
    enum Message: Equatable {
        /// Ask to Buy, or a payment awaiting approval.
        case pending
        case nothingToRestore
        case failed
    }

    public enum Action: ViewAction {
        case productResponse(Result<ProProduct, any Error>)
        case purchaseResponse(Result<PurchaseOutcome, any Error>)
        case restoreResponse(Result<Bool, any Error>)
        case view(View)

        @CasePathable
        public enum View: Sendable {
            case buyTapped
            case closeTapped
            case restoreTapped
            case task
        }
    }

    @Dependency(\.dismiss) var dismiss
    @Dependency(\.purchaseClient) var purchaseClient

    public init() {}

    public var body: some Reducer<State, Action> {
        Reduce { state, action in
            switch action {
            case let .productResponse(.success(product)):
                state.isLoadingProduct = false
                state.product = product

                return .none

            case .productResponse(.failure):
                // No price, so no Buy: offline, or the product isn't on sale in this storefront.
                state.isLoadingProduct = false

                return .none

            case .purchaseResponse(.success(.purchased)):
                state.isBusy = false
                // StoreKit reports a purchase made here only to its caller, not on the entitlement stream.
                state.$isPro.withLock { $0 = true }

                return .run { _ in
                    await dismiss()
                }

            case .purchaseResponse(.success(.pending)):
                state.isBusy = false
                state.message = .pending

                return .none

            case .purchaseResponse(.success(.cancelled)):
                state.isBusy = false

                return .none

            case .purchaseResponse(.failure), .restoreResponse(.failure):
                state.isBusy = false
                state.message = .failed

                return .none

            case let .restoreResponse(.success(ownsPro)):
                state.isBusy = false
                state.$isPro.withLock { $0 = ownsPro }
                guard ownsPro else {
                    state.message = .nothingToRestore

                    return .none
                }

                return .run { _ in
                    await dismiss()
                }

            case .view(.buyTapped):
                guard !state.isBusy, state.product != nil else {
                    return .none
                }

                state.isBusy = true
                state.message = nil

                return .run { send in
                    await send(.purchaseResponse(Result { try await purchaseClient.purchase() }))
                }

            case .view(.closeTapped):
                return .run { _ in
                    await dismiss()
                }

            case .view(.restoreTapped):
                guard !state.isBusy else {
                    return .none
                }

                state.isBusy = true
                state.message = nil

                return .run { send in
                    await send(.restoreResponse(Result { try await purchaseClient.restore() }))
                }

            case .view(.task):
                return .run { send in
                    await send(.productResponse(Result { try await purchaseClient.product() }))
                }
            }
        }
    }
}
