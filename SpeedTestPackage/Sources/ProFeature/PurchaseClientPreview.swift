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
}
