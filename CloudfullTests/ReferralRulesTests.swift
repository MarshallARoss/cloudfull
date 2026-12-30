//
//  ReferralRulesTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// One row of the table "who gets what" (spec 1.2), as the app sees it.
struct ReferralWhoRow: CustomTestStringConvertible {
    let name: String
    let person: ReferralPerson
    let type: ReferralPersonType
    let canShare: Bool
    let earns: Bool
    /// With the `trialCode` switch on.
    let mayAdd: Bool
    let link: ReferralLinkAction
    let variant: ReferralShareVariant
    var testDescription: String { name }
}

@Suite("ReferralRulesTests")
struct ReferralRulesTests {
    private static let trial = Access.monthly(expiresAt: nil, isTrial: true, willAutoRenew: true, inGracePeriod: false)
    private static let paid = Access.monthly(expiresAt: nil, isTrial: false, willAutoRenew: true, inGracePeriod: false)

    static let rows: [ReferralWhoRow] = [
        .init(name: "New, no plan", person: .init(access: .locked), type: .new,
              canShare: false, earns: true, mayAdd: true, link: .claim, variant: .monthly),
        .init(name: "In the 7 free days", person: .init(access: trial), type: .freeWeek,
              canShare: true, earns: true, mayAdd: true, link: .codeBox, variant: .monthly),
        .init(name: "In the friend's free month", person: .init(access: trial, claim: .joined), type: .friendMonth,
              canShare: true, earns: true, mayAdd: false, link: .keep, variant: .monthly),
        // monthly.100b, monthly.100 and monthly.299 are the same to the app: the server picks the offer.
        .init(name: "Pays each month, any price", person: .init(access: paid, everPaid: true), type: .pays,
              canShare: true, earns: true, mayAdd: false, link: .alreadyHave, variant: .monthly),
        .init(name: "Lifetime", person: .init(access: .lifetime, everPaid: true), type: .lifetime,
              canShare: true, earns: false, mayAdd: false, link: .alreadyHave, variant: .owner),
        .init(name: "Paid $6.99", person: .init(access: .legacy, everPaid: true), type: .early,
              canShare: true, earns: false, mayAdd: false, link: .alreadyHave, variant: .owner),
        .init(name: "Family member, plan", person: .init(access: paid, isFamilyPlan: true), type: .family,
              canShare: true, earns: false, mayAdd: false, link: .alreadyHave, variant: .family),
        .init(name: "Family member, Lifetime", person: .init(access: .lifetime, isFamilyPlan: true), type: .family,
              canShare: true, earns: false, mayAdd: false, link: .alreadyHave, variant: .family),
        .init(name: "Lapsed payer", person: .init(access: .locked, everPaid: true), type: .lapsed,
              canShare: false, earns: true, mayAdd: false, link: .codeBoxHadPlan, variant: .monthly),
        .init(name: "Free week ended, never paid", person: .init(access: .locked, trialExpiredUnpaid: true),
              type: .freeWeekEnded, canShare: false, earns: true, mayAdd: true, link: .claim, variant: .monthly),
        .init(name: "Friend's free month ended, never paid",
              person: .init(access: .locked, trialExpiredUnpaid: true, claim: .joined), type: .friendMonthEnded,
              canShare: false, earns: true, mayAdd: false, link: .keep, variant: .monthly),
    ]

    @Test("Every row of who gets what", arguments: rows)
    func who(row: ReferralWhoRow) {
        #expect(ReferralRules.type(row.person) == row.type)
        #expect(ReferralRules.canShare(row.person) == row.canShare)
        #expect(ReferralRules.earns(row.person) == row.earns)
        #expect(ReferralRules.mayAddCode(row.person, trialCode: true) == row.mayAdd)
        #expect(ReferralRules.linkAction(code: "K7MWP4XR", ownCode: "AAAAAAAA", person: row.person, trialCode: true) == row.link)
        #expect(ReferralRules.shareVariant(row.person) == row.variant)
    }

    @Test("A new person with an added code may add another one; after the join they may not")
    func claimStatus() {
        for (status, may) in [(ReferralClaimStatus.added, true), (.joined, false), (.paid, false), (.refunded, false)] {
            #expect(ReferralRules.mayAddCode(.init(access: .locked, claim: status), trialCode: true) == may, "\(status)")
        }
    }

    @Test("The free week without the trialCode switch: no code box, and a link keeps the code")
    func trialCodeOff() {
        let week = ReferralPerson(access: Self.trial)
        #expect(!ReferralRules.mayAddCode(week, trialCode: false))
        #expect(ReferralRules.linkAction(code: "K7MWP4XR", ownCode: nil, person: week, trialCode: false) == .keep)
        // A claim exists already: nothing.
        let claimed = ReferralPerson(access: Self.trial, claim: .added)
        #expect(ReferralRules.linkAction(code: "K7MWP4XR", ownCode: nil, person: claimed, trialCode: true) == .keep)
    }

    @Test("The own code always opens the share screen")
    func ownCode() {
        for row in Self.rows {
            #expect(ReferralRules.linkAction(code: "K7MWP4XR", ownCode: "K7MWP4XR", person: row.person, trialCode: true) == .share)
        }
    }

    @Test("The kind of /v1/me")
    func wireKind() {
        #expect(ReferralRules.wireKind(.init(access: .unknown)) == nil)
        #expect(ReferralRules.wireKind(.init(access: .locked)) == "none")
        #expect(ReferralRules.wireKind(.init(access: .legacy)) == "early")
        #expect(ReferralRules.wireKind(.init(access: .lifetime)) == "lifetime")
        #expect(ReferralRules.wireKind(.init(access: Self.trial)) == "trial")
        #expect(ReferralRules.wireKind(.init(access: Self.paid)) == "monthly")
        #expect(ReferralRules.wireKind(.init(access: Self.paid, isFamilyPlan: true)) == "family")
    }

    @Test("The reward screen: one for each status, only for new friends, hidden for 24 hours after a confirm")
    func rewardCard() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func card(_ status: ReferralRewardStatus, months: Int = 2, waiting: Int? = 5, paid: Int = 4, seen: Int = 1,
                  confirmed: Date? = nil) -> ReferralRewardCard? {
            ReferralRules.rewardCard(.init(status: status, months: months, friends: 0, waiting: waiting),
                                     paid: paid, seenPaid: seen, confirmedAt: confirmed, now: now)
        }
        #expect(card(.ready) == .ready(friends: 3, months: 2))
        #expect(card(.waitsFree) == .waitsFree(friends: 3, months: 5))
        #expect(card(.waitsFirstPayment) == .waitsFirstPayment(friends: 3, months: 5))
        #expect(card(.none) == nil)
        #expect(card(.ready, paid: 4, seen: 4) == nil)
        #expect(card(.ready, months: 0) == nil)
        #expect(card(.ready, confirmed: now.addingTimeInterval(-60)) == nil)
        #expect(card(.ready, confirmed: now.addingTimeInterval(-25 * 3600)) == .ready(friends: 3, months: 2))
    }

    @Test("The price screen: code added, friend paid for a lapsed payer only, else as today")
    func priceState() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let ready = ServerState.Reward(status: .ready, months: 3, friends: 3)
        func state(_ person: ReferralPerson, on: Bool = true, added: Bool = false,
                   reward: ServerState.Reward = .init()) -> ReferralPriceState {
            ReferralRules.priceState(featureOn: on, person: person, claimAdded: added, reward: reward,
                                     friends: 3, confirmedAt: nil, now: now)
        }
        #expect(state(.init(access: .locked)) == .normal)
        #expect(state(.init(access: .locked, claim: .added), added: true) == .codeAdded)
        #expect(state(.init(access: .locked, claim: .added), on: false, added: true) == .normal)
        #expect(state(.init(access: .locked, everPaid: true), reward: ready) == .friendPaid(friends: 3, months: 3))
        // A person who never paid sees the normal price screen, also with a month that waits.
        #expect(state(.init(access: .locked, trialExpiredUnpaid: true), reward: ready) == .normal)
        // The friend's month ended with no payment: the normal price screen.
        #expect(state(.init(access: .locked, claim: .joined), added: true) == .normal)
    }

    @Test("The order of the full screens, and everything that stops them")
    func coverOrder() {
        var all = ReferralCoverInputs(featureOn: true, gateClear: true, addedDue: true, rewardDue: true, giftDue: true,
                                      pushAskDue: true)
        #expect(ReferralRules.nextCover(all) == .added)
        all.addedDue = false
        #expect(ReferralRules.nextCover(all) == .friendPaid)
        all.rewardDue = false
        #expect(ReferralRules.nextCover(all) == .gift)
        all.giftDue = false
        #expect(ReferralRules.nextCover(all) == .pushAsk)
        all.pushAskDue = false
        #expect(ReferralRules.nextCover(all) == nil)

        let due = ReferralCoverInputs(featureOn: true, gateClear: true, rewardDue: true)
        #expect(ReferralRules.nextCover(due) == .friendPaid)
        let stops: [(String, (inout ReferralCoverInputs) -> Void)] = [
            ("off", { $0.featureOn = false }),
            ("price screen or onboarding", { $0.gateClear = false }),
            ("streak full screen", { $0.streakCoverUp = true }),
            ("streak pill", { $0.streakPillUp = true }),
            ("streak message due", { $0.streakMessageDue = true }),
            ("one of ours is up", { $0.screenUp = true }),
        ]
        for (name, stop) in stops {
            var inputs = due
            stop(&inputs)
            #expect(ReferralRules.nextCover(inputs) == nil, "\(name)")
        }
    }

    @Test("The share screen and You already have Cloudfull are dropped behind the price screen")
    func routesOverThePrice() {
        #expect(!ReferralRules.mayShow(.share, priceScreenUp: true))
        #expect(!ReferralRules.mayShow(.alreadyHave, priceScreenUp: true))
        #expect(ReferralRules.mayShow(.share, priceScreenUp: false))
        #expect(ReferralRules.mayShow(.codeBox(code: "K7MWP4XR", hadPlan: true), priceScreenUp: true))
        #expect(ReferralRules.mayShow(.delete, priceScreenUp: true))
    }

    @Test("The gift is due after an Empty Bin that freed space, once, with the feature on")
    func gift() {
        #expect(ReferralRules.giftDue(giftShown: false, featureOn: true, freedBytes: 1))
        #expect(!ReferralRules.giftDue(giftShown: true, featureOn: true, freedBytes: 1))
        #expect(!ReferralRules.giftDue(giftShown: false, featureOn: false, freedBytes: 1))
        #expect(!ReferralRules.giftDue(giftShown: false, featureOn: true, freedBytes: 0))
    }

    @Test("Only our host, https, and the two paths are our links")
    func links() {
        #expect(ReferralRules.code(in: URL(string: "https://get.cloudfull.app/f/k7mwp4xr?x=1")!) == "K7MWP4XR")
        for other in ["http://get.cloudfull.app/f/K7MWP4XR", "https://cloudfull.app/f/K7MWP4XR",
                      "https://get.cloudfull.app/delete", "https://get.cloudfull.app/f/SHORT",
                      "https://evil.com/?u=https://get.cloudfull.app/f/K7MWP4XR"] {
            #expect(ReferralRules.code(in: URL(string: other)!) == nil, "\(other)")
        }
        #expect(ReferralRules.isDeleteLink(URL(string: "https://get.cloudfull.app/delete")!))
        #expect(!ReferralRules.isDeleteLink(URL(string: "https://get.cloudfull.app/delete-me")!))
        #expect(!ReferralRules.isDeleteLink(URL(string: "https://cloudfull.app/delete")!))
    }
}
