//
//  FirstPaymentTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import StoreKit
import Foundation
@testable import Cloudfull

/// The first-payment marker (K25 to K27, F5): every rule of `FirstPayment.note` and
/// `FirstPayment.seedIfNeeded`, with throwaway defaults and plain stand-in transactions.
@Suite("FirstPaymentTests", .serialized)
@MainActor
struct FirstPaymentTests {

    private struct StandIn: AdTransactionFacts {
        var id: UInt64 = 100
        var originalID: UInt64 = 100
        var offerIsFreeTrial = false
        var expirationDate: Date? = nil
        var purchaseDate = Date(timeIntervalSince1970: 1_800_000_000)
        var price: Decimal? = Decimal(string: "9.99")
        var currencyIdentifier: String? = "USD"
        var reason: Transaction.Reason = .purchase
        var revocationDate: Date? = nil
        var ownershipType: Transaction.OwnershipType = .purchased
        var isUpgraded = false
        var appAccountToken: UUID? = nil
        var storeKitTransaction: Transaction? { nil }
    }

    private final class Log {
        var counts: [String] = []
        var facts: [String: String] = [:]
        var day = 3
        /// When set, the day comes from the payment's date, as in the app.
        var dayFor: ((Date) -> Int)?
    }

    private func makeSuite() -> UserDefaults {
        UserDefaults(suiteName: "FirstPaymentTests.\(UUID().uuidString)")!
    }

    /// `trial`: the `originalID` of a free trial this install started, ending now. Default: no trial.
    private func make(_ defaults: UserDefaults, _ log: Log, trial: UInt64? = nil) -> FirstPayment {
        if let trial {
            defaults.set(["\(trial)=\(Date().timeIntervalSince1970)"], forKey: FirstPayment.trialEndsKey)
        }
        return FirstPayment(defaults: defaults, record: FirstPayment.Record(
            count: { log.counts.append($0) },
            installFact: { log.facts[$0] = $1 },
            day: { log.dayFor?($0) ?? log.day }))
    }

    private func note(_ payment: FirstPayment, _ t: StandIn, kind: Usage.PurchaseProduct = .lifetime,
                      tier: String? = "t999", source: Entitlements.PaywallSource? = .onboardingEnd,
                      local: Bool = true, token: UUID? = nil) {
        payment.note(t, kind: kind, tier: tier, source: source, localPurchase: local, installToken: token)
    }

    // MARK: - note

    @Test("A real direct purchase sets the marker, the day, K25, K26 and F5")
    func directPurchaseSetsMarker() {
        let defaults = makeSuite()
        let log = Log()
        let payment = make(defaults, log)
        note(payment, StandIn())
        #expect(defaults.string(forKey: FirstPayment.markerKey) == "100")
        #expect(defaults.integer(forKey: FirstPayment.dayKey) == 3)
        #expect(log.counts == ["firstPaid.lifetime", "firstPaid.lifetime.t999", "firstPaid.lifetime.from.onboardingEnd"])
        #expect(log.facts["daysToFirst.paid"] == "3")
    }

    @Test("K26 counts the source word none when no paywall was up, and K25 skips a missing tier")
    func noSourceCountsNone() {
        let log = Log()
        note(make(makeSuite(), log), StandIn(), kind: .monthly, tier: nil, source: nil)
        #expect(log.counts == ["firstPaid.monthly", "firstPaid.monthly.from.none"])
    }

    @Test("A free trial does not set the marker")
    func trialIsNotPayment() {
        let defaults = makeSuite()
        note(make(defaults, Log()), StandIn(offerIsFreeTrial: true), kind: .monthly)
        #expect(defaults.string(forKey: FirstPayment.markerKey) == nil)
    }

    @Test("Family Sharing does not set the marker")
    func familyIsNotPayment() {
        let defaults = makeSuite()
        note(make(defaults, Log()), StandIn(ownershipType: .familyShared))
        #expect(defaults.string(forKey: FirstPayment.markerKey) == nil)
    }

    @Test("A revoked transaction does not set the marker")
    func revokedIsNotPayment() {
        let defaults = makeSuite()
        note(make(defaults, Log()), StandIn(revocationDate: Date()))
        #expect(defaults.string(forKey: FirstPayment.markerKey) == nil)
    }

    @Test("A listener transaction needs this install's token; another token or none does not count")
    func otherTokenIsNotPayment() {
        let mine = UUID()
        let defaults = makeSuite()
        let payment = make(defaults, Log())
        note(payment, StandIn(appAccountToken: UUID()), local: false, token: mine)
        note(payment, StandIn(appAccountToken: nil), local: false, token: mine)
        note(payment, StandIn(appAccountToken: mine), local: false, token: nil)
        #expect(defaults.string(forKey: FirstPayment.markerKey) == nil)
        note(payment, StandIn(appAccountToken: mine), local: false, token: mine)
        #expect(defaults.string(forKey: FirstPayment.markerKey) == "100")
    }

    @Test("A renewal of a plan with no trial this install recorded does not set the marker (an old Monthly payer)")
    func renewalWithoutTrialIgnored() {
        let defaults = makeSuite()
        defaults.set(true, forKey: FirstPayment.seedCheckedKey)
        let log = Log()
        note(make(defaults, log), StandIn(reason: .renewal), kind: .monthly)
        #expect(defaults.string(forKey: FirstPayment.markerKey) == nil)
        #expect(log.counts.isEmpty)
    }

    @Test("A renewal waits for the seed: before the seed check and without flow 2 it never sets the marker")
    func renewalWaitsForSeed() {
        for version in [nil, "1", "1.5"] as [String?] {
            let defaults = makeSuite()
            if let version { defaults.set(version, forKey: FirstPayment.flowVersionKey) }
            note(make(defaults, Log(), trial: 100), StandIn(reason: .renewal), kind: .monthly)
            #expect(defaults.string(forKey: FirstPayment.markerKey) == nil)
        }
        // A new install (flow 2) needs no seed check.
        let fresh = makeSuite()
        fresh.set("2", forKey: FirstPayment.flowVersionKey)
        note(make(fresh, Log(), trial: 100), StandIn(reason: .renewal), kind: .monthly)
        #expect(fresh.string(forKey: FirstPayment.markerKey) == "100")
        // A local purchase is never held back by the seed.
        let early = makeSuite()
        note(make(early, Log()), StandIn())
        #expect(early.string(forKey: FirstPayment.markerKey) == "100")
    }

    @Test("An upgraded (replaced) transaction does not set the marker")
    func upgradedIsNotPayment() {
        let defaults = makeSuite()
        note(make(defaults, Log()), StandIn(isUpgraded: true))
        #expect(defaults.string(forKey: FirstPayment.markerKey) == nil)
    }

    @Test("The second payment never replaces the marker and counts nothing")
    func secondPaymentIgnored() {
        let defaults = makeSuite()
        let log = Log()
        let payment = make(defaults, log)
        note(payment, StandIn(id: 100), kind: .monthly)
        let counted = log.counts.count
        note(payment, StandIn(id: 200))
        #expect(defaults.string(forKey: FirstPayment.markerKey) == "100")
        #expect(log.counts.count == counted)
    }

    @Test("Trial first, then the first paid renewal: the renewal sets the marker (the marker's own trial list)")
    func renewalAfterTrial() {
        let defaults = makeSuite()
        defaults.set("2", forKey: FirstPayment.flowVersionKey)
        let now = Date()
        let payment = make(defaults, Log())
        let trial = StandIn(id: 1, originalID: 1, offerIsFreeTrial: true, expirationDate: now.addingTimeInterval(-60),
                            purchaseDate: now.addingTimeInterval(-60))
        note(payment, trial, kind: .monthly)
        #expect(defaults.string(forKey: FirstPayment.markerKey) == nil)
        // A renewal of another plan (no trial of this install) does not count.
        note(payment, StandIn(id: 3, originalID: 3, reason: .renewal), kind: .monthly)
        #expect(defaults.string(forKey: FirstPayment.markerKey) == nil)
        note(payment, StandIn(id: 2, originalID: 1, reason: .renewal), kind: .monthly)
        #expect(defaults.string(forKey: FirstPayment.markerKey) == "2")
        // The ad facade's trial lists are never written by the marker.
        #expect(defaults.object(forKey: AdEvents.trialOriginalIDsKey) == nil)
    }

    @Test("F5 uses the payment's own date: a renewal charged on day 7 and seen on day 12 writes 7; a date before install writes 0")
    func dayFromPurchaseDate() {
        let install = Date(timeIntervalSince1970: 1_800_000_000)
        let day = 86_400.0
        // Seen on day 12: the app's "now" plays no part, only the purchase date does.
        let defaults = makeSuite()
        defaults.set(true, forKey: FirstPayment.seedCheckedKey)
        let log = Log()
        log.day = 12
        log.dayFor = { Usage.wholeDays(from: install, to: $0) }
        let mine = UUID()
        note(make(defaults, log, trial: 100),
             StandIn(purchaseDate: install.addingTimeInterval(7 * day + 3_600), reason: .renewal, appAccountToken: mine),
             kind: .monthly, local: false, token: mine)
        #expect(defaults.string(forKey: FirstPayment.markerKey) == "100")
        #expect(defaults.integer(forKey: FirstPayment.dayKey) == 7)
        #expect(log.facts["daysToFirst.paid"] == "7")

        let early = makeSuite()
        let earlyLog = Log()
        earlyLog.dayFor = { Usage.wholeDays(from: install, to: $0) }
        note(make(early, earlyLog), StandIn(purchaseDate: install.addingTimeInterval(-2 * day)))
        #expect(early.object(forKey: FirstPayment.dayKey) as? Int == 0)
        #expect(earlyLog.facts["daysToFirst.paid"] == "0")
    }

    @Test("K26: a trial's first paid renewal credits the paywall where the local purchase started the trial")
    func trialSourceCredited() {
        let defaults = makeSuite()
        defaults.set(true, forKey: FirstPayment.seedCheckedKey)
        let log = Log()
        let payment = make(defaults, log)
        note(payment, StandIn(id: 1, originalID: 1, offerIsFreeTrial: true), kind: .monthly, tier: nil, source: .keep)
        note(payment, StandIn(id: 2, originalID: 1, reason: .renewal), kind: .monthly, tier: nil, source: nil, local: true)
        #expect(log.counts == ["firstPaid.monthly", "firstPaid.monthly.from.keep"])
        // A renewal of another plan, with no saved trial source, still counts none.
        let other = makeSuite()
        other.set(true, forKey: FirstPayment.seedCheckedKey)
        let otherLog = Log()
        note(make(other, otherLog, trial: 9), StandIn(id: 3, originalID: 9, reason: .renewal),
             kind: .monthly, tier: nil, source: nil, local: true)
        #expect(otherLog.counts == ["firstPaid.monthly", "firstPaid.monthly.from.none"])
    }

    @Test("The marker's trial rule: a trial of another install or a revoked one is not kept; a renewal 35+ days after the trial end still counts")
    func ownTrialRule() {
        let defaults = makeSuite()
        defaults.set("2", forKey: FirstPayment.flowVersionKey)
        let mine = UUID()
        let payment = make(defaults, Log())
        note(payment, StandIn(id: 1, originalID: 1, offerIsFreeTrial: true, appAccountToken: UUID()), kind: .monthly,
             local: false, token: mine)
        note(payment, StandIn(id: 4, originalID: 4, offerIsFreeTrial: true, revocationDate: Date()), kind: .monthly)
        #expect(defaults.object(forKey: FirstPayment.trialEndsKey) == nil)
        let old = Date().addingTimeInterval(-(AdEvents.firstPaidFreshness + 86_400))
        defaults.set(["5=\(old.timeIntervalSince1970)"], forKey: FirstPayment.trialEndsKey)
        // The marker ignores the ad code's 35-day rule: a renewal seen long after the trial still counts.
        note(payment, StandIn(id: 6, originalID: 5, reason: .renewal), kind: .monthly)
        #expect(defaults.string(forKey: FirstPayment.markerKey) == "6")
    }

    @Test("The saved trial sources keep at most the trial list's size, newest last")
    func trialSourcesCapped() {
        let defaults = makeSuite()
        let payment = make(defaults, Log())
        for id in 1...UInt64(AdEvents.trialIDsCap + 3) {
            note(payment, StandIn(id: id, originalID: id, offerIsFreeTrial: true), kind: .monthly, source: .settings)
        }
        let entries = defaults.stringArray(forKey: FirstPayment.trialSourcesKey) ?? []
        #expect(entries.count == AdEvents.trialIDsCap)
        #expect(entries.last == "\(AdEvents.trialIDsCap + 3)=settings")
    }

    // MARK: - seed

    private func seeded(_ version: String?, _ access: Access, marker: String? = nil) -> (UserDefaults, Log) {
        let defaults = makeSuite()
        let log = Log()
        if let version { defaults.set(version, forKey: FirstPayment.flowVersionKey) }
        if let marker { defaults.set(marker, forKey: FirstPayment.markerKey) }
        make(defaults, log).seedIfNeeded(access: access)
        return (defaults, log)
    }

    private let paidMonthly = Access.monthly(expiresAt: nil, isTrial: false, willAutoRenew: true, inGracePeriod: false)
    private let trialMonthly = Access.monthly(expiresAt: nil, isTrial: true, willAutoRenew: true, inGracePeriod: false)

    @Test("Seed: an old install with Lifetime, legacy or a paid Monthly gets preUpdate and K27")
    func seedOldPayers() {
        for version in ["1", "1.5"] {
            for access in [Access.lifetime, .legacy, paidMonthly] {
                let (defaults, log) = seeded(version, access)
                #expect(defaults.string(forKey: FirstPayment.markerKey) == FirstPayment.preUpdate)
                #expect(log.counts == ["firstPaid.seededAtUpdate"])
                #expect(defaults.bool(forKey: FirstPayment.seedCheckedKey))
            }
        }
    }

    @Test("Seed: a new install (2), an undecided install, a trial and a locked person get no seed")
    func noSeed() {
        let (newInstall, newLog) = seeded("2", .lifetime)
        #expect(newInstall.string(forKey: FirstPayment.markerKey) == nil)
        #expect(newInstall.bool(forKey: FirstPayment.seedCheckedKey))
        #expect(newLog.counts.isEmpty)

        let (undecided, _) = seeded(nil, .lifetime)
        #expect(undecided.string(forKey: FirstPayment.markerKey) == nil)
        #expect(!undecided.bool(forKey: FirstPayment.seedCheckedKey))   // P8 decides the version later

        let (trial, _) = seeded("1", trialMonthly)
        #expect(trial.string(forKey: FirstPayment.markerKey) == nil)
        let (locked, _) = seeded("1", .locked)
        #expect(locked.string(forKey: FirstPayment.markerKey) == nil)
    }

    @Test("Seed: unknown access waits; the check runs once")
    func seedWaitsAndRunsOnce() {
        let defaults = makeSuite()
        defaults.set("1", forKey: FirstPayment.flowVersionKey)
        let payment = make(defaults, Log())
        payment.seedIfNeeded(access: .unknown)
        #expect(!defaults.bool(forKey: FirstPayment.seedCheckedKey))
        payment.seedIfNeeded(access: .locked)
        #expect(defaults.bool(forKey: FirstPayment.seedCheckedKey))
        payment.seedIfNeeded(access: .lifetime)   // the check already ran: no late seed
        #expect(defaults.string(forKey: FirstPayment.markerKey) == nil)
    }

    @Test("Seed: an existing marker is never replaced")
    func seedKeepsMarker() {
        let (defaults, log) = seeded("1", .lifetime, marker: "55")
        #expect(defaults.string(forKey: FirstPayment.markerKey) == "55")
        #expect(log.counts.isEmpty)
    }

    @Test("debugReset removes every first-payment key and the facade's Paid notes")
    func debugResetClears() {
        let defaults = makeSuite()
        defaults.set("1", forKey: FirstPayment.markerKey)
        defaults.set(2, forKey: FirstPayment.dayKey)
        defaults.set(true, forKey: FirstPayment.seedCheckedKey)
        defaults.set(["1.accepted"], forKey: AdEvents.paidNotedKey)
        defaults.set(["1=keep"], forKey: FirstPayment.trialSourcesKey)
        defaults.set(["1=0"], forKey: FirstPayment.trialEndsKey)
        defaults.set("1|0|lifetime||", forKey: FirstPayment.pendingKey)
        FirstPayment.debugReset(defaults: defaults)
        #expect(defaults.object(forKey: FirstPayment.pendingKey) == nil)
        #expect(defaults.object(forKey: AdEvents.paidNotedKey) == nil)
        #expect(defaults.object(forKey: FirstPayment.trialSourcesKey) == nil)
        #expect(defaults.object(forKey: FirstPayment.trialEndsKey) == nil)
        #expect(defaults.string(forKey: FirstPayment.markerKey) == nil)
        #expect(defaults.object(forKey: FirstPayment.dayKey) == nil)
        #expect(defaults.object(forKey: FirstPayment.seedCheckedKey) == nil)
    }
}
