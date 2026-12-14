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
    }

    private func makeSuite() -> UserDefaults {
        UserDefaults(suiteName: "FirstPaymentTests.\(UUID().uuidString)")!
    }

    private func make(_ defaults: UserDefaults, _ log: Log) -> FirstPayment {
        FirstPayment(defaults: defaults, record: FirstPayment.Record(
            count: { log.counts.append($0) },
            installFact: { log.facts[$0] = $1 },
            day: { log.day }))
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

    @Test("A reason other than purchase or renewal does not set the marker")
    func otherReasonIsNotPayment() {
        let defaults = makeSuite()
        note(make(defaults, Log()), StandIn(reason: .renewal), kind: .monthly)
        #expect(defaults.string(forKey: FirstPayment.markerKey) == "100")   // a renewal after a trial counts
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

    @Test("Trial first, then the first paid renewal: the renewal sets the marker")
    func renewalAfterTrial() {
        let defaults = makeSuite()
        let payment = make(defaults, Log())
        note(payment, StandIn(id: 1, offerIsFreeTrial: true), kind: .monthly)
        #expect(defaults.string(forKey: FirstPayment.markerKey) == nil)
        note(payment, StandIn(id: 2, reason: .renewal), kind: .monthly)
        #expect(defaults.string(forKey: FirstPayment.markerKey) == "2")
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

    @Test("debugReset removes the three keys")
    func debugResetClears() {
        let defaults = makeSuite()
        defaults.set("1", forKey: FirstPayment.markerKey)
        defaults.set(2, forKey: FirstPayment.dayKey)
        defaults.set(true, forKey: FirstPayment.seedCheckedKey)
        FirstPayment.debugReset(defaults: defaults)
        #expect(defaults.string(forKey: FirstPayment.markerKey) == nil)
        #expect(defaults.object(forKey: FirstPayment.dayKey) == nil)
        #expect(defaults.object(forKey: FirstPayment.seedCheckedKey) == nil)
    }
}
