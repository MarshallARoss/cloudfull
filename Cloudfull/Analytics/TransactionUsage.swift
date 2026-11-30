//
//  TransactionUsage.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import StoreKit

/// Counts the renewals and the refunds of the unlock products in the usage record
/// (`renewal.monthly`, `refund.<product>`), once for each transaction id.
///
/// StoreKit can hand the same transaction to `Entitlements.handle` again (one that was not finished,
/// or one the listener and a direct call both see), so the ids that were counted are kept in
/// `UserDefaults`, one bounded list for renewals and one for refunds. A refund of a renewal has the
/// same id as the renewal, so the two lists are separate.
///
/// Analytics only: the call has no `await`, changes nothing the purchase path reads, and runs
/// before `transaction.finish()` without delaying it.
struct TransactionUsage {
    enum Kind: Equatable {
        case renewal(tier: String?)
        case refund(product: Usage.PurchaseProduct, tier: String?)
    }

    static let renewalIDsKey = "usage.countedRenewalIDs"
    static let refundIDsKey = "usage.countedRefundIDs"
    /// Each list keeps this many ids, newest last. A renewal comes once a month, so 64 ids cover
    /// more than five years.
    static let cap = 64

    var defaults: UserDefaults
    var record: @MainActor (Kind) -> Void

    @MainActor static var live: TransactionUsage {
        TransactionUsage(defaults: .standard, record: { kind in
            switch kind {
            case .renewal(let tier): Usage.shared.renewal(tier: tier)
            case .refund(let product, let tier): Usage.shared.refund(product, tier: tier)
            }
        })
    }

    /// Pure. A revoked unlock transaction is a refund, whatever its reason. A monthly unlock
    /// transaction with the reason `.renewal` that is not revoked is a renewal. A purchase, a
    /// restore (StoreKit hands back the original purchase) and a tip are neither.
    @MainActor static func kind(productID: String, reason: Transaction.Reason, isRevoked: Bool) -> Kind? {
        guard StoreProducts.unlockIDs.contains(productID),
              let product = Usage.purchaseProduct(for: productID) else { return nil }
        let tier = StoreProducts.tier(of: productID)
        if isRevoked { return .refund(product: product, tier: tier) }
        if product == .monthly, reason == .renewal { return .renewal(tier: tier) }
        return nil
    }

    /// Records the transaction when it is a renewal or a refund and its id was not counted yet.
    /// The id is stored before the count, so a second call for it finds it.
    @MainActor
    func note(productID: String, id: UInt64, reason: Transaction.Reason, isRevoked: Bool) {
        guard let kind = Self.kind(productID: productID, reason: reason, isRevoked: isRevoked) else { return }
        let key: String
        switch kind {
        case .renewal: key = Self.renewalIDsKey
        case .refund: key = Self.refundIDsKey
        }
        var counted = defaults.stringArray(forKey: key) ?? []
        guard !counted.contains(String(id)) else { return }
        counted.append(String(id))
        if counted.count > Self.cap { counted.removeFirst(counted.count - Self.cap) }
        defaults.set(counted, forKey: key)
        record(kind)
    }
}
