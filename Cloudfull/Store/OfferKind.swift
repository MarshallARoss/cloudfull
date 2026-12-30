//
//  OfferKind.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import StoreKit

/// The one rule for every free month: what kind of period a transaction is, from its offer type and
/// payment mode. Access, the payment record, the counts and the ad events all read this.
enum OfferKind: Equatable {
    /// Money moved: the normal price, or a paid offer (also a paid offer code).
    case paid
    /// The 7 free days (Apple's introductory offer).
    case introTrial
    /// A free month from an offer code: a friend's month.
    case codeFree
    /// Any other free period: a sharer's free month (a promotional offer).
    case promoFree

    /// The reference name of the friend's offer code. Apple gives it back as the offer id.
    static let friendOfferName = "friend-month"

    static func of(_ type: Transaction.OfferType?, _ mode: Transaction.Offer.PaymentMode?) -> OfferKind {
        guard mode == .freeTrial else { return .paid }
        if type == .introductory { return .introTrial }
        if type == .code { return .codeFree }
        return .promoFree
    }

    /// No money moved for this period.
    var isFree: Bool { self != .paid }
    /// A free period at the start of a plan: the person has not paid for it yet.
    var isFreeStart: Bool { self == .introTrial || self == .codeFree }
}

extension Transaction {
    var offerKind: OfferKind { .of(offer?.type, offer?.paymentMode) }
}

/// The mark of a tap that opened Apple's code page: when, and on which paywall. It drives the
/// polling after the return and remembers the paywall source. It is NOT the proof that this
/// install redeemed anything.
enum RedeemPending {
    static let key = "referral.redeemPending"

    static func save(source: Entitlements.PaywallSource?, at date: Date = Date(), defaults: UserDefaults = .standard) {
        var value: [String: Any] = ["at": date.timeIntervalSince1970]
        if let source { value["source"] = source.rawValue }
        defaults.set(value, forKey: key)
    }

    static func current(defaults: UserDefaults = .standard) -> (at: Date, source: Entitlements.PaywallSource?)? {
        guard let value = defaults.dictionary(forKey: key), let at = value["at"] as? Double else { return nil }
        let source = (value["source"] as? String).flatMap(Entitlements.PaywallSource.init(rawValue:))
        return (Date(timeIntervalSince1970: at), source)
    }

    static func clear(defaults: UserDefaults = .standard) { defaults.removeObject(forKey: key) }
}

/// The `originalID`s of the plans that THIS install started or extended with a code. Their later
/// charges count as bought here, although a purchase in the App Store carries no token.
enum CodePlans {
    static let key = "referral.codeOriginalIDs"
    static let cap = 20

    static func contains(_ originalID: UInt64, defaults: UserDefaults = .standard) -> Bool {
        (defaults.stringArray(forKey: key) ?? []).contains(String(originalID))
    }

    /// A charge of such a plan counts as bought here only with no token (a purchase in the App Store) or with
    /// this install's. Another device's token means another device counts it.
    @MainActor static func isLocal(_ originalID: UInt64, token: UUID?, defaults: UserDefaults = .standard) -> Bool {
        contains(originalID, defaults: defaults)
            && (token == nil || token == AdEvents.installAccountToken(defaults: defaults))
    }

    static func add(_ originalID: UInt64, defaults: UserDefaults = .standard) {
        var ids = defaults.stringArray(forKey: key) ?? []
        guard !ids.contains(String(originalID)) else { return }
        ids.append(String(originalID))
        if ids.count > cap { ids.removeFirst(ids.count - cap) }
        defaults.set(ids, forKey: key)
    }
}

/// The friend's claim that this install saved (`referral.claim`, spec 4.4). `ReferralStore` writes it
/// with `save`; the money code reads it, also at launch before any referral code runs.
enum SavedClaim {
    static let key = "referral.claim"

    static func save(code: String, status: String, defaults: UserDefaults = .standard) {
        defaults.set(["code": code, "status": status], forKey: key)
    }

    static func current(defaults: UserDefaults = .standard) -> (code: String, status: String)? {
        guard let value = defaults.dictionary(forKey: key) as? [String: String],
              let code = value["code"], let status = value["status"] else { return nil }
        return (code, status)
    }

    static func clear(defaults: UserDefaults = .standard) { defaults.removeObject(forKey: key) }

    /// Added or joined: a free month that arrives now belongs to this claim.
    static func isOpen(defaults: UserDefaults = .standard) -> Bool {
        let status = current(defaults: defaults)?.status
        return status == "added" || status == "joined"
    }
}

/// The signed offer in the answer of `/v1/reward` (spec 3.4). The field names are the wire names.
struct RewardOffer: Codable, Equatable {
    var months: Int
    var productId: String
    var offerId: String
    var jws: String
}
