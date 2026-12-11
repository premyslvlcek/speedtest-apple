//
//  PurchaseClient.swift
//  ProFeature
//
//  Created by Premysl Vlcek on 02.12.2026.
//

import Dependencies
import DependenciesMacros
import Sharing

/// The Pro unlock: one non-consumable in-app purchase, through StoreKit 2.
@DependencyClient
public struct PurchaseClient: Sendable {
    /// The product as the App Store sells it here: its localized price.
    public var product: @Sendable () async throws -> ProProduct
    public var purchase: @Sendable () async throws -> PurchaseOutcome
    /// Asks the App Store for this Apple ID's purchases again, then answers whether it owns Pro.
    public var restore: @Sendable () async throws -> Bool
    /// Whether this Apple ID (or its family) owns Pro: the current answer first, then every change made outside this
    /// app (a purchase on another device, Ask to Buy approved, a refund, Family Sharing turned off). A purchase or a
    /// restore made here doesn't arrive on this stream: StoreKit reports those only to their caller.
    public var entitlement: @Sendable () -> AsyncStream<Bool> = { .finished }
}

public struct ProProduct: Equatable, Sendable {
    /// The price in the store's currency, formatted by the App Store ("$4.99", "129,00 Kč").
    public let displayPrice: String

    public init(displayPrice: String) {
        self.displayPrice = displayPrice
    }
}

public enum PurchaseOutcome: Equatable, Sendable {
    case purchased
    /// Waiting for someone else: Ask to Buy, or a payment that needs approval. The entitlement arrives later.
    case pending
    case cancelled
}

public extension DependencyValues {
    @DependencyEntry(liveValue: PurchaseClient.live, previewValue: PurchaseClient.preview)
    var purchaseClient = PurchaseClient()
}

public extension SharedReaderKey where Self == InMemoryKey<Bool>.Default {
    /// Whether Pro is unlocked, kept current by the app from `PurchaseClient.entitlement`, and by
    /// the paywall after a purchase or a restore. Not stored: StoreKit is
    /// the source of truth on every launch.
    static var isPro: Self {
        Self[.inMemory("isPro"), default: false]
    }
}
