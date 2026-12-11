//
//  PurchaseClientPreview.swift
//  ProFeature
//
//  Created by Premysl Vlcek on 02.12.2026.
//

public extension PurchaseClient {
    /// For previews and the scripted run: a price, a purchase that goes through, and no Pro until then.
    static var preview: PurchaseClient {
        PurchaseClient(
            product: { ProProduct(displayPrice: "$4.99") },
            purchase: { .purchased },
            restore: { false },
            entitlement: { AsyncStream { $0.yield(false) } }
        )
    }

    /// Pro already owned: for trying Pro features on a device, where the local StoreKit file only works when Xcode
    /// launches the app.
    static var owned: PurchaseClient {
        PurchaseClient(
            product: { ProProduct(displayPrice: "$4.99") },
            purchase: { .purchased },
            restore: { true },
            entitlement: { AsyncStream { $0.yield(true) } }
        )
    }
}
