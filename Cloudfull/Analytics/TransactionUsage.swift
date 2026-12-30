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
/// StoreKit can hand the same transaction to `Entitlements` again (one that was not finished, or one
/// the listener and `finishUnfinished` both see), so the ids that were counted are kept in
/// `UserDefaults`, one bounded list for renewals and one for refunds. A refund of a renewal has the
/// same id as the renewal, so the two lists are separate.
///
/// Only the buyer's own purchase counts as `renewal.*` and `refund.*`:
/// - A Family Sharing transaction (`ownershipType` not `.purchased`) counts nothing: a revoked one
///   is the buyer ending the sharing, not a refund.
/// - A transaction whose `appAccountToken` is another install's token (the same buyer on another
///   device) counts in a companion key, `renewalOtherInstall.monthly` or
///   `refundOtherInstall.<product>`, so one renewal is not counted once for each device. After a
///   reinstall the buyer's own renewals land here too (the new install makes a new token).
/// - A transaction with no token (bought before the token existed, or an offer-code redemption)
///   counts in `renewalNoToken.monthly` or `refundNoToken.<product>`: it cannot be tied to one
///   install. A report adds the three keys for a total.
///
/// A free renewal (a free month from a code or a promotional offer) is not a renewal payment and
/// counts nothing.
///
/// Analytics only: the call has no `await`, changes nothing the purchase path reads, and runs
/// before `transaction.finish()` without delaying it.
struct TransactionUsage {
    enum Kind: Equatable {
        case renewal(tier: String?)
        case refund(product: Usage.PurchaseProduct, tier: String?)
        case renewalOtherInstall
        case refundOtherInstall(product: Usage.PurchaseProduct)
        case renewalNoToken
        case refundNoToken(product: Usage.PurchaseProduct)
    }

    static let renewalIDsKey = "usage.countedRenewalIDs"
    static let refundIDsKey = "usage.countedRefundIDs"
    /// Each list keeps this many ids, newest last. A renewal comes once a month, so 64 ids cover
    /// more than five years.
    static let cap = 64

    var defaults: UserDefaults
    var record: @MainActor (Kind) -> Void
    /// This install's `appAccountToken`.
    var installToken: @MainActor () -> UUID?

    /// The live wiring. `defaults` holds the counted ids and this install's token.
    @MainActor static func live(defaults: UserDefaults) -> TransactionUsage {
        TransactionUsage(
            defaults: defaults,
            record: { kind in
                switch kind {
                case .renewal(let tier): Usage.shared.renewal(tier: tier)
                case .refund(let product, let tier): Usage.shared.refund(product, tier: tier)
                case .renewalOtherInstall: Usage.shared.renewalOtherInstall()
                case .refundOtherInstall(let product): Usage.shared.refundOtherInstall(product)
                case .renewalNoToken: Usage.shared.renewalNoToken()
                case .refundNoToken(let product): Usage.shared.refundNoToken(product)
                }
            },
            installToken: { AdEvents.installAccountToken(defaults: defaults) }
        )
    }

    @MainActor static var live: TransactionUsage { live(defaults: .standard) }

    /// Pure. Nothing unless the buyer owns the transaction (`.purchased`). A revoked unlock
    /// transaction is a refund, whatever its reason. A monthly unlock transaction with the reason
    /// `.renewal` that is not revoked and not free (`isFree`) is a renewal. A purchase, a restore (StoreKit hands back the
    /// original purchase) and a tip are neither. A token that is not this install's moves the count
    /// to the other-install key, and no token to the no-token key.
    @MainActor
    static func kind(productID: String, reason: Transaction.Reason, isRevoked: Bool,
                     ownership: Transaction.OwnershipType = .purchased,
                     accountToken: UUID? = nil, installToken: UUID? = nil, isFree: Bool = false) -> Kind? {
        guard ownership == .purchased,
              StoreProducts.isUnlockProduct(productID),
              let product = Usage.purchaseProduct(for: productID) else { return nil }
        let tier = StoreProducts.tier(of: productID)
        enum Owner { case thisInstall, otherInstall, noToken }
        let owner: Owner = accountToken == nil ? .noToken : (accountToken == installToken ? .thisInstall : .otherInstall)
        if isRevoked {
            switch owner {
            case .thisInstall: return .refund(product: product, tier: tier)
            case .otherInstall: return .refundOtherInstall(product: product)
            case .noToken: return .refundNoToken(product: product)
            }
        }
        if product == .monthly, reason == .renewal, !isFree {
            switch owner {
            case .thisInstall: return .renewal(tier: tier)
            case .otherInstall: return .renewalOtherInstall
            case .noToken: return .renewalNoToken
            }
        }
        return nil
    }

    /// Records the transaction when it is a renewal or a refund and its id was not counted yet.
    /// The id is stored before the count, so a second call for it finds it. `Usage` keeps a count
    /// that arrives while its session is sealed, so a stored id never hides a lost count.
    @MainActor
    func note(productID: String, id: UInt64, reason: Transaction.Reason, isRevoked: Bool,
              ownership: Transaction.OwnershipType = .purchased, accountToken: UUID? = nil, isFree: Bool = false) {
        guard let kind = Self.kind(productID: productID, reason: reason, isRevoked: isRevoked,
                                   ownership: ownership, accountToken: accountToken,
                                   installToken: installToken(), isFree: isFree) else { return }
        let key: String
        switch kind {
        case .renewal, .renewalOtherInstall, .renewalNoToken: key = Self.renewalIDsKey
        case .refund, .refundOtherInstall, .refundNoToken: key = Self.refundIDsKey
        }
        var counted = defaults.stringArray(forKey: key) ?? []
        guard !counted.contains(String(id)) else { return }
        counted.append(String(id))
        if counted.count > Self.cap { counted.removeFirst(counted.count - Self.cap) }
        defaults.set(counted, forKey: key)
        record(kind)
    }

    /// The same for a StoreKit `Transaction`.
    @MainActor
    func note(_ transaction: Transaction) {
        note(productID: transaction.productID, id: transaction.id, reason: transaction.reason,
             isRevoked: transaction.revocationDate != nil, ownership: transaction.ownershipType,
             accountToken: transaction.appAccountToken, isFree: transaction.offerKind.isFree)
    }
}
