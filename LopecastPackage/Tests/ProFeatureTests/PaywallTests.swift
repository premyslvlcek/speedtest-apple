//
//  PaywallTests.swift
//  ProFeatureTests
//
//  Created by Premysl Vlcek on 02.12.2026.
//

import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Testing
import TestSupport

@testable import ProFeature

/// The Pro sheet against a fake App Store.
@MainActor
@Suite(.mainSerialExecutor) struct PaywallTests {
    nonisolated static let product = ProProduct(displayPrice: "$4.99")

    @Test func theSheetLoadsThePrice() async {
        let store = TestStore(initialState: Paywall.State()) {
            Paywall()
        } withDependencies: {
            $0.purchaseClient.product = { Self.product }
        }

        await store.send(\.view.task)
        await store.receive(\.productResponse.success) {
            $0.isLoadingProduct = false
            $0.product = Self.product
        }
    }

    /// Offline, say: no price, so Buy stays disabled.
    @Test func withoutAPriceThereIsNothingToBuy() async {
        let store = TestStore(initialState: Paywall.State()) {
            Paywall()
        } withDependencies: {
            $0.purchaseClient.product = { throw URLError(.notConnectedToInternet) }
        }

        await store.send(\.view.task)
        await store.receive(\.productResponse.failure) {
            $0.isLoadingProduct = false
        }
        await store.send(\.view.buyTapped)
    }

    /// StoreKit reports a purchase made here only to its caller, so the sheet unlocks Pro itself.
    @Test func aPurchaseThatGoesThroughUnlocksProAndClosesTheSheet() async {
        let dismissed = LockIsolated(false)
        let store = TestStore(initialState: Self.loaded()) {
            Paywall()
        } withDependencies: {
            $0.purchaseClient.purchase = { .purchased }
            $0.dismiss = DismissEffect { dismissed.setValue(true) }
        }

        await store.send(\.view.buyTapped) {
            $0.isBusy = true
        }
        await store.receive(\.purchaseResponse.success) {
            $0.isBusy = false
            $0.$isPro.withLock { $0 = true }
        }

        #expect(dismissed.value)
    }

    /// Ask to Buy: the sheet stays and says it's waiting; the entitlement arrives later.
    @Test func aPendingPurchaseSaysItIsWaiting() async {
        let store = TestStore(initialState: Self.loaded()) {
            Paywall()
        } withDependencies: {
            $0.purchaseClient.purchase = { .pending }
        }

        await store.send(\.view.buyTapped) {
            $0.isBusy = true
        }
        await store.receive(\.purchaseResponse.success) {
            $0.isBusy = false
            $0.message = .pending
        }
    }

    @Test func aCancelledPurchaseChangesNothing() async {
        let store = TestStore(initialState: Self.loaded()) {
            Paywall()
        } withDependencies: {
            $0.purchaseClient.purchase = { .cancelled }
        }

        await store.send(\.view.buyTapped) {
            $0.isBusy = true
        }
        await store.receive(\.purchaseResponse.success) {
            $0.isBusy = false
        }
    }

    @Test func aFailedPurchaseSaysSo() async {
        let store = TestStore(initialState: Self.loaded()) {
            Paywall()
        } withDependencies: {
            $0.purchaseClient.purchase = { throw PurchaseClient.StoreError.unverified }
        }

        await store.send(\.view.buyTapped) {
            $0.isBusy = true
        }
        await store.receive(\.purchaseResponse.failure) {
            $0.isBusy = false
            $0.message = .failed
        }
    }

    @Test func aRestoreThatFindsNothingSaysSo() async {
        let store = TestStore(initialState: Self.loaded()) {
            Paywall()
        } withDependencies: {
            $0.purchaseClient.restore = { false }
        }

        await store.send(\.view.restoreTapped) {
            $0.isBusy = true
        }
        await store.receive(\.restoreResponse.success) {
            $0.isBusy = false
            $0.message = .nothingToRestore
        }
    }

    @Test func aRestoreThatFindsProUnlocksItAndClosesTheSheet() async {
        let dismissed = LockIsolated(false)
        let store = TestStore(initialState: Self.loaded()) {
            Paywall()
        } withDependencies: {
            $0.purchaseClient.restore = { true }
            $0.dismiss = DismissEffect { dismissed.setValue(true) }
        }

        await store.send(\.view.restoreTapped) {
            $0.isBusy = true
        }
        await store.receive(\.restoreResponse.success) {
            $0.isBusy = false
            $0.$isPro.withLock { $0 = true }
        }

        #expect(dismissed.value)
    }

    private static func loaded() -> Paywall.State {
        var state = Paywall.State()
        state.isLoadingProduct = false
        state.product = product
        return state
    }
}
