//
//  ReferralRules.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// The rules of "Give a month, get a month" as pure functions: who gets what, what a friend link does, which
/// screen is due, and in which order. No StoreKit call, no network, no stored value.

/// What the app knows about the person.
struct ReferralPerson: Equatable {
    var access: Access = .unknown
    /// A real charge was seen (`Entitlements.everPaid`).
    var everPaid = false
    var isFamilyPlan = false
    /// The free week ended with no charge.
    var trialExpiredUnpaid = false
    /// The status of the friend's claim, when there is one.
    var claim: ReferralClaimStatus?
}

/// The rows of "who gets what".
enum ReferralPersonType: Equatable {
    /// No plan and never paid. Also while the app does not know yet.
    case new
    case freeWeek
    case friendMonth
    /// A paid monthly plan, at any price.
    case pays
    case lifetime
    /// Paid $6.99 for the app.
    case early
    case family
    /// Paid before, no plan now.
    case lapsed
    case freeWeekEnded
    case friendMonthEnded
}

/// What a friend link (or the code of the App Clip) does.
enum ReferralLinkAction: Equatable {
    /// The person's own code: the share screen.
    case share
    /// Claim now. The price screen then shows the free month.
    case claim
    /// The free week: the code box with the code filled in. The person taps "Add".
    case codeBox
    /// Nothing shows. The code is kept when there is no claim yet.
    case keep
    /// Paid before, no plan now: the code box over the price screen with "for new people only".
    case codeBoxHadPlan
    /// "You already have Cloudfull".
    case alreadyHave
}

/// A screen that a link or a message asked for.
enum ReferralRoute: Equatable {
    case share
    case alreadyHave
    /// `source`: how the code that fills the box came in.
    case codeBox(code: String, hadPlan: Bool, source: ClaimSource = .link)
    /// The "Delete your link?" alert.
    case delete
}

/// What the price screen shows.
enum ReferralPriceState: Equatable {
    case normal
    /// A friend's code is added: "1 month free then ...", "Start my free month".
    case codeAdded
    /// A lapsed payer with a month that is ready.
    case friendPaid(friends: Int, months: Int)
}

/// The screen for a friend who paid.
enum ReferralRewardCard: Equatable {
    /// "Confirm with Apple". `months` is the length of this confirm.
    case ready(friends: Int, months: Int)
    /// A free month runs already. `months` counts all months that wait.
    case waitsFree(friends: Int, months: Int)
    /// The person has not paid yet. `months` counts all months that wait.
    case waitsFirstPayment(friends: Int, months: Int)
}

/// The full screens of the root layer, first to last.
enum ReferralCoverKind: Equatable {
    /// "Your free month is added" (the free week).
    case added
    case friendPaid
    case gift
    case pushAsk
}

struct ReferralCoverInputs: Equatable {
    var featureOn = false
    /// `MessageGate.live().isClear`: the price screen and the onboarding are not up, and so on.
    var gateClear = false
    var streakCoverUp = false
    var streakPillUp = false
    var streakMessageDue = false
    /// A referral screen is up already. Nothing replaces it.
    var screenUp = false
    var addedDue = false
    var rewardDue = false
    var giftDue = false
    var pushAskDue = false
}

/// Which share screen (and which gift screen) the person gets.
enum ReferralShareVariant: Equatable {
    /// With "Friends who joined / paid / Free months total".
    case monthly
    /// Lifetime and $6.99: "Give a friend 1 month free".
    case owner
    case family
}

enum ReferralRules {
    /// A confirm hides the row and the screen for at most this long.
    static let confirmedLifetime: TimeInterval = 24 * 3600

    // MARK: Who

    static func type(_ p: ReferralPerson) -> ReferralPersonType {
        switch p.access {
        case .legacy: return .early
        case .lifetime: return p.isFamilyPlan ? .family : .lifetime
        case .monthly(_, let isTrial, _, _):
            if p.isFamilyPlan { return .family }
            if !isTrial { return .pays }
            return p.claim.map { $0 >= .joined } == true ? .friendMonth : .freeWeek
        case .locked, .unknown, .fork: return typeWithNoPlan(p)
        #if DEBUG
        case .debugUnlocked: return typeWithNoPlan(p)
        #endif
        }
    }

    private static func typeWithNoPlan(_ p: ReferralPerson) -> ReferralPersonType {
        if p.everPaid { return .lapsed }
        if p.claim.map({ $0 >= .joined }) == true { return .friendMonthEnded }
        return p.trialExpiredUnpaid ? .freeWeekEnded : .new
    }

    /// The person has a plan, so the gift row and the share screen are theirs. A person with no plan is
    /// behind the price screen.
    static func canShare(_ p: ReferralPerson) -> Bool {
        switch type(p) {
        case .freeWeek, .friendMonth, .pays, .lifetime, .early, .family: return true
        case .new, .lapsed, .freeWeekEnded, .friendMonthEnded: return false
        }
    }

    /// A friend who pays gives this person a free month (now or later).
    static func earns(_ p: ReferralPerson) -> Bool {
        switch type(p) {
        case .lifetime, .early, .family: return false
        default: return true
        }
    }

    static func shareVariant(_ p: ReferralPerson) -> ReferralShareVariant {
        switch type(p) {
        case .lifetime, .early: return .owner
        case .family: return .family
        default: return .monthly
        }
    }

    /// "New" = never paid. The free week counts only with the `trialCode` switch.
    static func mayAddCode(_ p: ReferralPerson, trialCode: Bool) -> Bool {
        if p.everPaid { return false }
        if let claim = p.claim, claim >= .joined { return false }
        switch type(p) {
        case .lifetime, .early, .family, .pays, .lapsed, .friendMonth, .friendMonthEnded: return false
        case .freeWeek: return trialCode
        case .new, .freeWeekEnded: return true
        }
    }

    /// The free week: a redeem works only while the plan renews.
    static func renews(_ p: ReferralPerson) -> Bool {
        if case .monthly(_, _, let willAutoRenew, _) = p.access { return willAutoRenew }
        return true
    }

    /// The `kind` of `/v1/me`.
    static func wireKind(_ p: ReferralPerson) -> String? {
        switch p.access {
        case .unknown: return nil
        case .legacy: return "early"
        case .lifetime: return p.isFamilyPlan ? "family" : "lifetime"
        case .monthly(_, let isTrial, _, _): return p.isFamilyPlan ? "family" : (isTrial ? "trial" : "monthly")
        case .locked, .fork: return "none"
        #if DEBUG
        case .debugUnlocked: return "none"
        #endif
        }
    }

    // MARK: A link

    static func linkAction(code: String, ownCode: String?, person p: ReferralPerson, trialCode: Bool) -> ReferralLinkAction {
        if code == ownCode { return .share }
        switch type(p) {
        case .new, .freeWeekEnded: return p.claim.map { $0 >= .joined } == true ? .keep : .claim
        case .friendMonth, .friendMonthEnded: return .keep
        case .freeWeek: return trialCode && p.claim == nil ? .codeBox : .keep
        case .lapsed: return .codeBoxHadPlan
        case .pays, .lifetime, .early, .family: return .alreadyHave
        }
    }

    /// The share screen and "You already have Cloudfull" are dropped when the price screen is up. They never
    /// wait behind it. The code box and the delete alert open over it.
    static func mayShow(_ route: ReferralRoute, priceScreenUp: Bool) -> Bool {
        switch route {
        case .share, .alreadyHave: return !priceScreenUp
        case .codeBox, .delete: return true
        }
    }

    // MARK: Screens that are due

    static func giftDue(giftShown: Bool, featureOn: Bool, freedBytes: Int64) -> Bool {
        !giftShown && featureOn && freedBytes > 0
    }

    /// A confirm hides the row and the screen at once, for at most 24 hours.
    static func isConfirmed(at confirmedAt: Date?, now: Date) -> Bool {
        guard let confirmedAt else { return false }
        let age = now.timeIntervalSince(confirmedAt)
        return age >= 0 && age < confirmedLifetime
    }

    /// The months of the Settings row "Your free month is ready", or nil for no row.
    static func readyMonths(_ reward: ServerState.Reward, confirmedAt: Date?, now: Date) -> Int? {
        guard reward.status == .ready, reward.months > 0, !isConfirmed(at: confirmedAt, now: now) else { return nil }
        return reward.months
    }

    /// The screen for friends who paid since the last one. Nil when there is nothing new.
    static func rewardCard(_ reward: ServerState.Reward, paid: Int, seenPaid: Int, confirmedAt: Date?,
                           now: Date) -> ReferralRewardCard? {
        let friends = paid - seenPaid
        guard friends > 0 else { return nil }
        switch reward.status {
        case .none: return nil
        case .ready:
            guard let months = readyMonths(reward, confirmedAt: confirmedAt, now: now) else { return nil }
            return .ready(friends: friends, months: months)
        // The server can say "waits" with no month left (a refund, or the confirm took the last one).
        case .waitsFree: return reward.waiting > 0 ? .waitsFree(friends: friends, months: reward.waiting) : nil
        case .waitsFirstPayment:
            return reward.waiting > 0 ? .waitsFirstPayment(friends: friends, months: reward.waiting) : nil
        }
    }

    /// `friends`: the friends that the lapsed payer's screen names.
    static func priceState(featureOn: Bool, person p: ReferralPerson, claimAdded: Bool, reward: ServerState.Reward,
                           friends: Int, confirmedAt: Date?, now: Date) -> ReferralPriceState {
        guard featureOn else { return .normal }
        // Only a person who paid before. A never-payer sees the normal price screen.
        if type(p) == .lapsed, let months = readyMonths(reward, confirmedAt: confirmedAt, now: now) {
            return .friendPaid(friends: max(1, friends), months: months)
        }
        if claimAdded, mayAddCode(p, trialCode: false) { return .codeAdded }
        return .normal
    }

    // MARK: Order

    /// The order: price screen and onboarding (both in `gateClear`), streak message, then ours. "Added" comes
    /// first: the person asked for it a moment ago.
    static func nextCover(_ i: ReferralCoverInputs) -> ReferralCoverKind? {
        guard i.featureOn, i.gateClear, !i.streakCoverUp, !i.streakPillUp, !i.streakMessageDue, !i.screenUp
        else { return nil }
        if i.addedDue { return .added }
        if i.rewardDue { return .friendPaid }
        if i.giftDue { return .gift }
        if i.pushAskDue { return .pushAsk }
        return nil
    }

    // MARK: Addresses

    /// `https://get.cloudfull.app/delete`.
    static func isDeleteLink(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host()?.lowercased() == ReferralCode.host
            && (url.path() == "/delete" || url.path() == "/delete/")
    }

    /// The code of a friend link. Nil for every other address.
    static func code(in url: URL) -> String? {
        guard url.scheme?.lowercased() == "https", url.host()?.lowercased() == ReferralCode.host,
              url.path().hasPrefix("/f/") else { return nil }
        return ReferralCode.parse(url.absoluteString)
    }
}
