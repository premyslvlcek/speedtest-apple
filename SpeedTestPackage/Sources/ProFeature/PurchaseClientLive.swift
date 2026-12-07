//
//  PurchaseClientLive.swift
//  ProFeature
//
//  Created by Premysl Vlcek on 02.12.2026.
//

import StoreKit

public extension PurchaseClient {
    /// The in-app purchase's ID in App Store Connect and in `Lopecast.storekit`. Permanent.
    static let productID = "cz.silverden.lopecast.pro"

    enum StoreError: Error, Equatable {
        case productUnavailable
        /// StoreKit couldn't verify the transaction's signature.
        case unverified
    }

    static var live: PurchaseClient {
        PurchaseClient(
            product: {
                try await ProProduct(displayPrice: storeProduct().displayPrice)
            },
            purchase: {
                switch try await storeProduct().purchase() {
                case let .success(.verified(transaction)):
                    await transaction.finish()
                    return .purchased

                case .success(.unverified):
                    throw StoreError.unverified

                case .pending:
                    return .pending

                case .userCancelled:
                    return .cancelled

                @unknown default:
                    return .cancelled
                }
            },
            restore: {
                try await AppStore.sync()
                return await ownsPro()
            },
            entitlement: {
                AsyncStream { continuation in
                    let task = Task {
                        await continuation.yield(ownsPro())
                        for await update in Transaction.updates {
                            // A purchase made elsewhere arrives here unfinished; finishing it tells StoreKit it's
                            // been delivered.
                            if case let .verified(transaction) = update {
                                await transaction.finish()
                            }
                            await continuation.yield(ownsPro())
                        }
                        continuation.finish()
                    }
                    continuation.onTermination = { _ in
                        task.cancel()
                    }
                }
            }
        )
    }

    private static func storeProduct() async throws -> Product {
        guard let product = try await Product.products(for: [productID]).first else {
            throw StoreError.productUnavailable
        }

        return product
    }

    /// A verified, unrevoked entitlement to the product: bought by this Apple ID or shared by its family.
    private static func ownsPro() async -> Bool {
        for await result in Transaction.currentEntitlements {
            guard case let .verified(transaction) = result else {
                continue
            }
            if transaction.productID == productID, transaction.revocationDate == nil {
                return true
            }
        }
        return false
    }
}
