//
//  ReferralMoneyStoreKitTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import StoreKit
import StoreKitTest
import Foundation
@testable import Cloudfull

/// Everything one test instance writes goes here: its own defaults suite, usage record, ad sink and
/// first-payment marker. The host app's own `Entitlements.shared` hears the same test transactions, and
/// it writes only to the standard defaults and `Usage.shared`.
@MainActor
private final class MoneyRig {
    let name = "ReferralMoneyStoreKitTests.\(UUID().uuidString)"
    let defaults: UserDefaults
    let usage: Usage
    let sink = FakeAdSink()
    let adLog = AdUsageLog()
    private(set) var events: AdEvents
    var paymentCounts: [String] = []
    private(set) var payment: FirstPayment!
    var kinds: [TransactionUsage.Kind] = []
    var joinedCalls = 0
    let source = FakeStoreFactsSource()
    let token: UUID

    /// `decided: false`: the ad launch decision has not been made yet (`decide`).
    init(decided: Bool = true) {
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        defaults.set("2", forKey: FirstPayment.flowVersionKey)
        self.defaults = defaults
        usage = Usage(defaults: defaults)
        usage.beginSession(cold: false)
        token = AdEvents.installAccountToken(defaults: defaults)
        let sink = sink
        events = AdEvents(defaults: defaults, now: { Date() }, makeSinks: { _ in [sink] }, usage: adLog.usage)
        if decided { decide() }
        payment = FirstPayment(defaults: defaults, record: FirstPayment.Record(
            count: { [weak self] in self?.paymentCounts.append($0) }, installFact: { _, _ in }, day: { _ in 0 }))
    }

    deinit { UserDefaults().removePersistentDomain(forName: name) }

    func decide() {
        events.apply(AdGateResult(sdksMayStart: true, appleAdsMayRun: true),
                     keys: AdKeys(metaAppID: "1", metaClientToken: "t", tiktokAppID: nil, tiktokAccessToken: nil,
                                  hasFirebaseConfig: false))
    }

    /// As after a kill: a new ad facade on the same saved values, before its launch decision.
    func killAdFacade() {
        let sink = sink
        events = AdEvents(defaults: defaults, now: { Date() }, makeSinks: { _ in [sink] }, usage: adLog.usage)
    }

    var live: LiveStoreFactsSource {
        LiveStoreFactsSource(testFirstPayment: payment, testAdEvents: events, defaults: defaults)
    }

    func make(source other: StoreFactsSource? = nil, secondLookDelay: TimeInterval = 30,
              extraArguments: [String] = []) -> Entitlements {
        let token = token
        let counter = TransactionUsage(defaults: defaults, record: { [weak self] in self?.kinds.append($0) },
                                       installToken: { token })
        let facts = RigFactsSource(fake: source, live: LiveStoreFactsSource(testFirstPayment: payment, testAdEvents: events,
                                                                           defaults: defaults))
        let entitlements = Entitlements(source: other ?? facts, transactionUsage: counter, defaults: defaults,
                                        secondLookDelay: secondLookDelay, isOnline: { true }, pathKnown: { true },
                                        launchArguments: ProcessInfo.processInfo.arguments + extraArguments,
                                        startPathHolds: { false }, installKindNote: { _ in },
                                        firstPayment: payment, adEvents: events, usage: usage)
        entitlements.onCodeMonthStarted = { [weak self] in self?.joinedCalls += 1 }
        return entitlements
    }

    /// What this instance's usage record holds, without the session's own keys.
    var counts: [String: Int] { usage.current.counts }
    var joined: String? { usage.installFact("referral.joined") }
    var adTrialEnd: [String: Double] { defaults.dictionary(forKey: AdEvents.trialEndDatesKey) as? [String: Double] ?? [:] }
    func markerTrialEnd(_ originalID: UInt64) -> Double? {
        (defaults.stringArray(forKey: FirstPayment.trialEndsKey) ?? [])
            .first { $0.hasPrefix("\(originalID)=") }.flatMap { Double($0.split(separator: "=")[1]) }
    }
}

/// The rig's fake store, with the real entitlement read writing to the rig's own records.
private final class RigFactsSource: StoreFactsSource {
    let fake: FakeStoreFactsSource
    let live: LiveStoreFactsSource
    init(fake: FakeStoreFactsSource, live: LiveStoreFactsSource) {
        self.fake = fake
        self.live = live
    }
    var canMakePayments: Bool { fake.canMakePayments }
    func appTransaction() async -> AppTransactionFacts? { await fake.appTransaction() }
    func currentEntitlements() async -> [EntitlementFact] {
        if fake.hideEntitlements { return [] }
        return await live.currentEntitlements().filter { !fake.hiddenProductIDs.contains($0.productID) }
    }
    func subscriptionStatuses(for product: Product) async throws -> [Product.SubscriptionInfo.Status] {
        try await fake.subscriptionStatuses(for: product)
    }
    func paymentHistory() async -> PaymentHistory { await fake.paymentHistory() }
    func products() async throws -> [Product] { try await fake.products() }
    func sync() async throws { try await fake.sync() }
    func isEligibleForIntroOffer(_ product: Product) async -> Bool { await fake.isEligibleForIntroOffer(product) }
}

private func codeKeys(owner: String) -> [String: Int] {
    ["purchase.viaOfferCode": 1, "purchase.monthly.success": 1, "purchase.monthly.100.success": 1,
     "purchaseElsewhere.monthly.\(owner)": 1]
}

private let friendCode: Product.PurchaseOption = .codeOffer(referenceName: "friend-month")

private func daysAgo(_ days: Double, _ behavior: Product.PurchaseOption.SubscriptionRenewalBehavior = .renewUntilNow) -> Product.PurchaseOption {
    .purchaseDate(Date().addingTimeInterval(-days * 86_400), renewalBehavior: behavior)
}

extension EntitlementsStoreKitTests {

    // MARK: Helpers

    /// The first verified transaction in `Transaction.all` that matches, polled for up to 25 s.
    private func moneyTransaction(_ matches: @escaping (Transaction) -> Bool) async throws -> VerificationResult<Transaction> {
        let deadline = Date().addingTimeInterval(25)
        while Date() < deadline {
            for await result in Transaction.all {
                if case .verified(let transaction) = result, matches(transaction) { return result }
            }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        struct NeverArrived: Error {}
        throw NeverArrived()
    }

    private func moneyResult(_ id: UInt64) async throws -> VerificationResult<Transaction> {
        try await moneyTransaction { $0.id == id }
    }

    private func moneyRefresh(_ entitlements: Entitlements, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(10)
        await entitlements.refresh()
        while !condition(), Date() < deadline {
            try? await Task.sleep(nanoseconds: 300_000_000)
            await entitlements.refresh()
        }
    }

    /// Waits until the host app has finished every test transaction, so none is "unfinished" any more.
    private func finishEverything() async {
        try? await Task.sleep(nanoseconds: 500_000_000)
        for await result in Transaction.unfinished {
            if case .verified(let transaction) = result { await transaction.finish() }
        }
    }

    private func sharedCounts(_ keys: [String]) -> [Int] { keys.map { Usage.shared.current.counts[$0] ?? 0 } }

    /// Keys that say "bought" or "trial": a free month writes none of them.
    private var boughtKeys: [String] {
        ["purchase.monthly.trialStart", "purchase.monthly.100.trialStart", "paywall.hard.trialStarted",
         "paywall.hard.monthlyBought", "purchase.monthly.from.onboardingEnd", "firstPaid.monthly"]
    }

    private func isTrialPlan(_ access: Access) -> Bool? {
        if case .monthly(_, let isTrial, _, _) = access { return isTrial }
        return nil
    }

    // MARK: A friend's code month

    @Test("Referral: a new friend's code month, on the price screen: a trial, one set of code counts, StartTrial once, no bought word")
    func newFriendCodeMonth() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        SavedClaim.save(code: "K7MWP4XR", status: "added", defaults: rig.defaults)
        RedeemPending.save(source: .onboardingEnd, defaults: rig.defaults)
        Usage.shared.beginSession(cold: false)
        let entitlements = rig.make(secondLookDelay: 0)
        await moneyRefresh(entitlements) { entitlements.factsSettled }
        #expect(entitlements.access == .locked)
        entitlements.presentOnboardingPaywall()
        let before = sharedCounts(boughtKeys)

        let start = try await session.buyProduct(identifier: StoreProducts.monthly, options: [friendCode])
        #expect(start.offerKind == .codeFree)
        #expect(start.offer?.id == OfferKind.friendOfferName)
        #expect(start.appAccountToken == nil)
        let result = try await moneyResult(start.id)
        await entitlements.handle(result)
        await entitlements.handle(result)
        await moneyRefresh(entitlements) { entitlements.access.isUnlocked }

        #expect(isTrialPlan(entitlements.access) == true)
        #expect(!entitlements.everPaid)
        #expect(!entitlements.isFamilyPlan)
        #expect(entitlements.paywallRequest == nil)
        #expect(rig.counts == codeKeys(owner: "noToken"))
        #expect(rig.joined == "1")
        #expect(rig.joinedCalls == 1)
        #expect(sharedCounts(boughtKeys) == before)
        #expect(rig.kinds.isEmpty)
        #expect(rig.sink.events == [.trialStarted(AdPurchase(kind: .monthly, price: 0, currencyCode: start.currency?.identifier, storeKitTransaction: nil))])
        #expect(rig.payment.knowsTrial(originalID: start.originalID))
        #expect(rig.payment.marker == nil)
        #expect(rig.paymentCounts.isEmpty)
        #expect(CodePlans.contains(start.originalID, defaults: rig.defaults))
        #expect(RedeemPending.current(defaults: rig.defaults) == nil)
        let history = await LiveStoreFactsSource().paymentHistory()
        #expect(!history.hasPayment)
    }

    @Test("Referral: a code month with this install's token counts the same, as this install's")
    func codeMonthWithToken() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        SavedClaim.save(code: "K7MWP4XR", status: "joined", defaults: rig.defaults)
        let entitlements = rig.make()
        let start = try await session.buyProduct(identifier: StoreProducts.monthly, options: [friendCode, .appAccountToken(rig.token)])
        await entitlements.handle(try await moneyResult(start.id))
        #expect(rig.counts == codeKeys(owner: "thisInstall"))
        #expect(rig.joined == "1")
        #expect(rig.sink.events.count == 1)
    }

    @Test("Referral: a code month seen after 3 days counts, sends no StartTrial and remembers the trial")
    func codeMonthSeenLate() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        SavedClaim.save(code: "K7MWP4XR", status: "added", defaults: rig.defaults)
        let entitlements = rig.make()
        let start = try await session.buyProduct(identifier: StoreProducts.monthly, options: [daysAgo(3), friendCode])
        await entitlements.handle(try await moneyResult(start.id))
        #expect(rig.counts == codeKeys(owner: "noToken"))
        #expect(rig.joined == "1")
        #expect(rig.sink.events.isEmpty)
        #expect(rig.adTrialEnd[String(start.originalID)] == start.expirationDate?.timeIntervalSince1970)
        #expect(rig.payment.knowsTrial(originalID: start.originalID))
    }

    @Test("Referral: a code month that this install did not add and did not start: counts only")
    func codeMonthFromElsewhere() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        let entitlements = rig.make()
        let start = try await session.buyProduct(identifier: StoreProducts.monthly, options: [friendCode])
        await entitlements.handle(try await moneyResult(start.id))
        await moneyRefresh(entitlements) { entitlements.access.isUnlocked }
        #expect(isTrialPlan(entitlements.access) == true)
        #expect(rig.counts == codeKeys(owner: "noToken"))
        #expect(rig.joined == nil)
        #expect(rig.joinedCalls == 0)
        #expect(rig.sink.events.isEmpty)
        #expect(!rig.payment.knowsTrial(originalID: start.originalID))
        #expect(!CodePlans.contains(start.originalID, defaults: rig.defaults))
    }

    @Test("Referral: a code month that ends unpaid is a trial that ended, not a lapsed payer")
    func codeMonthEndsUnpaid() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        SavedClaim.save(code: "K7MWP4XR", status: "joined", defaults: rig.defaults)
        _ = try await session.buyProduct(identifier: StoreProducts.monthly, options: [daysAgo(40, .cancelImmediately), friendCode])
        let entitlements = rig.make(secondLookDelay: 0)
        await moneyRefresh(entitlements) { entitlements.factsSettled && entitlements.trialExpiredUnpaid }
        #expect(entitlements.access == .locked)
        #expect(!entitlements.everPaid)
        #expect(entitlements.trialExpiredUnpaid)
        #expect(entitlements.hardReasonNow == "trialExpired")
        #expect(rig.payment.marker == nil)
        #expect(rig.sink.events.isEmpty)
    }

    @Test("Referral: the friend's first real charge, on an app opened days late: renewal, first payment, Subscribe and Paid once")
    func firstChargeAfterCodeMonth() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        SavedClaim.save(code: "K7MWP4XR", status: "added", defaults: rig.defaults)
        let entitlements = rig.make()
        // The code month began 40 days ago, so Apple charged the first month about 9 days ago.
        _ = try await session.buyProduct(identifier: StoreProducts.monthly, options: [daysAgo(40), friendCode])
        let month = try await moneyTransaction { $0.offerKind == .codeFree }
        let charge = try await moneyTransaction { $0.reason == .renewal && $0.offerKind == .paid }
        await entitlements.handle(month)
        await entitlements.handle(charge)
        await entitlements.handle(charge)

        await moneyRefresh(entitlements) { entitlements.everPaid }

        guard case .verified(let paid) = charge else { return }
        #expect(isTrialPlan(entitlements.access) == false)
        #expect(entitlements.everPaid)
        #expect(rig.kinds == [.renewalNoToken])
        #expect(rig.payment.marker == String(paid.id))
        #expect(rig.paymentCounts == ["firstPaid.monthly", "firstPaid.monthly.100", "firstPaid.monthly.from.none"])
        let money = AdPurchase(kind: .monthly, price: paid.price, currencyCode: paid.currency?.identifier, storeKitTransaction: nil)
        #expect(paid.price == 1)
        #expect(rig.sink.events == [.subscribed(money), .paid(money)])
    }

    // MARK: The free week

    /// A free week that started 3 days ago. The renewal that the test forces at its end carries the code.
    private func startFreeWeek(_ rig: MoneyRig, knownHere: Bool, withToken: Bool = true) async throws -> Transaction {
        var options: Set<Product.PurchaseOption> = [daysAgo(3)]
        if withToken { options.insert(.appAccountToken(rig.token)) }
        let week = try await session.buyProduct(identifier: StoreProducts.monthly, options: options)
        #expect(week.offerKind == .introTrial)
        if knownHere {
            rig.payment.note(week, kind: .monthly, tier: "100", source: .onboardingEnd, localPurchase: true, installToken: nil)
            rig.events.rememberLateTrial(AdPurchaseFact(week, kind: .monthly, localPurchase: true))
        }
        return week
    }

    @Test("Referral: a code added in the free week (Apple writes a renewal): the trial goes on, the trial end moves, no second StartTrial; then the first charge")
    func codeInTheFreeWeek() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        SavedClaim.save(code: "K7MWP4XR", status: "added", defaults: rig.defaults)
        let week = try await startFreeWeek(rig, knownHere: true)
        let entitlements = rig.make()
        RedeemPending.save(source: nil, defaults: rig.defaults)
        _ = try await session.buyProduct(identifier: StoreProducts.monthly, options: [.appAccountToken(rig.token), friendCode])
        try session.forceRenewalOfSubscription(productIdentifier: StoreProducts.monthly)
        let month = try await moneyTransaction { $0.offerKind == .codeFree }
        guard case .verified(let t) = month else { return }
        #expect(t.reason == .renewal)
        #expect(t.originalID == week.originalID)
        await entitlements.handle(month)
        #expect(RedeemPending.current(defaults: rig.defaults) == nil)
        var asks = 0
        let again = await entitlements.pollAfterRedeem(times: [0]) { asks += 1; return true }
        #expect(again == .nothing)
        #expect(asks == 0)
        await moneyRefresh(entitlements) { entitlements.access.isUnlocked }

        #expect(isTrialPlan(entitlements.access) == true)
        #expect(!entitlements.everPaid)
        #expect(rig.counts == codeKeys(owner: "thisInstall"))
        #expect(rig.joined == "1")
        #expect(rig.joinedCalls == 1)
        #expect(rig.sink.events.isEmpty)
        #expect(rig.kinds.isEmpty)   // a $0 month is not a renewal payment
        #expect(rig.markerTrialEnd(t.originalID) == t.expirationDate?.timeIntervalSince1970)
        #expect(rig.adTrialEnd[String(t.originalID)] == t.expirationDate?.timeIntervalSince1970)
        #expect(CodePlans.contains(t.originalID, defaults: rig.defaults))

        try session.forceRenewalOfSubscription(productIdentifier: StoreProducts.monthly)
        let charge = try await moneyTransaction { $0.reason == .renewal && $0.offerKind == .paid }
        await entitlements.handle(charge)
        guard case .verified(let paid) = charge else { return }
        #expect(rig.payment.marker == String(paid.id))
        #expect(rig.kinds == [.renewal(tier: "100")])
        let money = AdPurchase(kind: .monthly, price: paid.price, currencyCode: paid.currency?.identifier, storeKitTransaction: nil)
        #expect(rig.sink.events == [.subscribed(money), .paid(money)])
    }

    @Test("Referral: a code in the free week on an install that did not start the week (a renewal, no token): the claim is the proof")
    func codeInTheFreeWeekNewInstall() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        SavedClaim.save(code: "K7MWP4XR", status: "added", defaults: rig.defaults)
        _ = try await startFreeWeek(rig, knownHere: false, withToken: false)
        let entitlements = rig.make()
        _ = try await session.buyProduct(identifier: StoreProducts.monthly, options: [friendCode])
        try session.forceRenewalOfSubscription(productIdentifier: StoreProducts.monthly)
        let month = try await moneyTransaction { $0.offerKind == .codeFree }
        guard case .verified(let t) = month else { return }
        #expect(t.reason == .renewal)
        await entitlements.handle(month)

        #expect(rig.counts == codeKeys(owner: "noToken"))
        #expect(rig.joined == "1")
        #expect(rig.payment.knowsTrial(originalID: t.originalID))
        #expect(rig.adTrialEnd[String(t.originalID)] == t.expirationDate?.timeIntervalSince1970)
        #expect(rig.sink.events.isEmpty)   // the plan started with the free week: no second StartTrial
    }

    @Test("Referral: a code after a free week that ended (Apple writes a purchase): no second StartTrial, the trial end moves")
    func codeAfterTheFreeWeekEnded() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        SavedClaim.save(code: "K7MWP4XR", status: "added", defaults: rig.defaults)
        let week = try await session.buyProduct(identifier: StoreProducts.monthly, options: [daysAgo(20, .cancelImmediately)])
        rig.payment.note(week, kind: .monthly, tier: "100", source: nil, localPurchase: true, installToken: nil)
        rig.events.rememberLateTrial(AdPurchaseFact(week, kind: .monthly, localPurchase: true))
        let entitlements = rig.make()
        let start = try await session.buyProduct(identifier: StoreProducts.monthly, options: [friendCode])
        #expect(start.reason == .purchase)
        #expect(start.originalID == week.originalID)
        RedeemPending.save(source: nil, defaults: rig.defaults)
        await entitlements.handle(try await moneyResult(start.id))
        #expect(RedeemPending.current(defaults: rig.defaults) == nil)
        var asks = 0
        let again = await entitlements.pollAfterRedeem(times: [0]) { asks += 1; return true }
        #expect(again == .nothing)
        #expect(asks == 0)

        #expect(rig.counts == codeKeys(owner: "noToken"))
        #expect(rig.joined == "1")
        #expect(rig.sink.events.isEmpty)
        #expect(rig.markerTrialEnd(start.originalID) == start.expirationDate?.timeIntervalSince1970)
        #expect(rig.adTrialEnd[String(start.originalID)] == start.expirationDate?.timeIntervalSince1970)
        #expect(CodePlans.contains(start.originalID, defaults: rig.defaults))
    }

    // MARK: The other two paths to `noteCodeMonth`

    @Test("Referral: a code month left unfinished by a closed app is counted before it is finished")
    func unfinishedCodeMonth() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        rig.source.hideEntitlements = true   // no entitlement read, so the backstop cannot count it
        SavedClaim.save(code: "K7MWP4XR", status: "added", defaults: rig.defaults)
        let start = try await session.buyProduct(identifier: StoreProducts.monthly, options: [friendCode])
        let result = try await moneyResult(start.id)
        // No suspension between these two lines: the listener of this instance has not started.
        let entitlements = rig.make()
        await entitlements.finishUnfinishedTransaction(result)
        await entitlements.refresh()
        #expect(rig.counts == codeKeys(owner: "noToken"))
        #expect(rig.joined == "1")
        #expect(rig.sink.events.count == 1)
    }

    @Test("Referral: a finished code month that nothing counted is picked up by the entitlement read, once")
    func entitlementBackstop() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        SavedClaim.save(code: "K7MWP4XR", status: "added", defaults: rig.defaults)
        _ = try await session.buyProduct(identifier: StoreProducts.monthly, options: [friendCode])
        await finishEverything()
        let entitlements = rig.make()
        await moneyRefresh(entitlements) { rig.joinedCalls > 0 }
        await entitlements.refresh()
        #expect(rig.counts == codeKeys(owner: "noToken"))
        #expect(rig.joined == "1")
        #expect(rig.joinedCalls == 1)
    }

    @Test("Referral: the entitlement read credits the charge of a code plan as bought on this install")
    func entitlementReadCreditsCodePlan() async throws {
        defer {
            tearDown()
            UserDefaults.standard.removeObject(forKey: CodePlans.key)
            for key in [FirstPayment.flowVersionKey, AdEvents.trialOriginalIDsKey, AdEvents.trialConvertedIDsKey,
                        AdEvents.trialEndDatesKey, AdEvents.sentTransactionIDsKey] {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        FirstPayment.debugReset(defaults: .standard)
        UserDefaults.standard.set("2", forKey: FirstPayment.flowVersionKey)
        let start = try await session.buyProduct(identifier: StoreProducts.monthly, options: [friendCode])
        FirstPayment.shared.note(start, kind: .monthly, tier: "100", source: nil, localPurchase: true,
                                 installToken: nil, startsCodeMonth: true)
        try session.forceRenewalOfSubscription(productIdentifier: StoreProducts.monthly)
        let charge = try await moneyTransaction { $0.reason == .renewal && $0.offerKind == .paid }
        guard case .verified(let paid) = charge else { return }
        await finishEverything()

        // Control: a plan that no code started here: the entitlement read credits nothing.
        // The host app's own listener may have taken the code month and listed the plan: forget that.
        UserDefaults.standard.removeObject(forKey: CodePlans.key)
        UserDefaults.standard.removeObject(forKey: FirstPayment.markerKey)
        _ = await LiveStoreFactsSource().currentEntitlements()
        #expect(FirstPayment.shared.marker == nil)

        CodePlans.add(paid.originalID)
        _ = await LiveStoreFactsSource().currentEntitlements()
        #expect(FirstPayment.shared.marker == String(paid.id))
    }

    // MARK: A sharer's free month

    @Test("Referral: a free month on an active plan is nothing to the counts and ads; the charge after it is a normal renewal")
    func sharerFreeMonthActive() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        rig.defaults.set("123", forKey: FirstPayment.markerKey)   // this sharer paid long ago
        let entitlements = rig.make()
        _ = try await session.buyProduct(identifier: StoreProducts.legacyMonthly, options: [.appAccountToken(rig.token)])
        await moneyRefresh(entitlements) { entitlements.access.isUnlocked }
        try await Task.sleep(nanoseconds: 500_000_000)   // the first purchase is counted by now
        Usage.shared.beginSession(cold: false)
        let keys = ["purchase.viaOfferCode", "purchase.monthly.success", "purchaseElsewhere.monthly.noToken",
                    "purchaseElsewhere.monthly.thisInstall", "firstPaid.monthly"]
        let before = sharedCounts(keys)
        _ = try await session.buyProduct(identifier: StoreProducts.legacyMonthly,
                                         options: [.appAccountToken(rig.token), .promotionalOffer(id: "give_1_299")])
        try session.forceRenewalOfSubscription(productIdentifier: StoreProducts.legacyMonthly)
        let free = try await moneyTransaction { $0.offerKind == .promoFree }
        await entitlements.handle(free)
        await moneyRefresh(entitlements) { entitlements.access.isUnlocked }

        #expect(isTrialPlan(entitlements.access) == false)
        #expect(entitlements.everPaid)
        #expect(sharedCounts(keys) == before)
        #expect(rig.kinds.isEmpty)   // a $0 month is not a renewal payment
        #expect(rig.counts.isEmpty)
        #expect(rig.joined == nil)
        #expect(rig.sink.events.isEmpty)
        #expect(rig.payment.marker == "123")

        try session.forceRenewalOfSubscription(productIdentifier: StoreProducts.legacyMonthly)
        guard case .verified(let freeMonth) = free else { return }
        let charge = try await moneyTransaction { $0.offerKind == .paid && $0.reason == .renewal && $0.id > freeMonth.id }
        await entitlements.handle(charge)
        #expect(rig.kinds == [.renewal(tier: "299")])
        #expect(rig.sink.events.isEmpty)
        #expect(rig.payment.marker == "123")
    }

    @Test("Referral: a lapsed sharer's free month (Apple writes a purchase) is no sale: no counts, no StartTrial, no trial record")
    func sharerFreeMonthLapsed() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        _ = try await session.buyProduct(identifier: StoreProducts.legacyMonthly, options: [daysAgo(70, .cancelImmediately)])
        let entitlements = rig.make()
        await moneyRefresh(entitlements) { entitlements.access == .locked && entitlements.everPaid }
        Usage.shared.beginSession(cold: false)
        let keys = ["purchase.viaOfferCode", "purchase.monthly.success", "purchase.monthly.299.success",
                    "purchaseElsewhere.monthly.noToken", "purchaseElsewhere.monthly.thisInstall", "purchase.monthly.trialStart"]
        let before = sharedCounts(keys)
        // This install's token, so only the offer rule keeps the ad events away.
        let month = try await session.buyProduct(identifier: StoreProducts.legacyMonthly,
                                                 options: [.promotionalOffer(id: "give_1_299"),
                                                           .appAccountToken(AdEvents.installAccountToken())])
        #expect(month.offerKind == .promoFree)
        #expect(month.reason == .purchase)
        await entitlements.handle(try await moneyResult(month.id))
        await moneyRefresh(entitlements) { entitlements.access.isUnlocked }

        #expect(isTrialPlan(entitlements.access) == false)
        #expect(entitlements.everPaid)
        #expect(sharedCounts(keys) == before)
        #expect(rig.counts.isEmpty)
        #expect(rig.sink.events.isEmpty)
        #expect(rig.payment.marker == nil)
        #expect(!rig.payment.knowsTrial(originalID: month.originalID))
        #expect(rig.adTrialEnd.isEmpty)
    }

    @Test("Referral: a free promo month is not a payment in the history")
    func promoMonthIsNotAPayment() async throws {
        defer { tearDown() }
        // A sharer who never paid: the 7 free days, then a free promo month. No money moved at all.
        _ = try await session.buyProduct(identifier: StoreProducts.monthly)
        _ = try await session.buyProduct(identifier: StoreProducts.monthly, options: [.promotionalOffer(id: "give_1_100b")])
        try session.forceRenewalOfSubscription(productIdentifier: StoreProducts.monthly)
        _ = try await moneyTransaction { $0.offerKind == .promoFree }
        let history = await LiveStoreFactsSource().paymentHistory()
        #expect(!history.hasPayment)
    }

    // MARK: Confirm a free month

    @Test("Referral: a lapsed sharer confirms on an older plan: the app unlocks at once, with the token and the signed offer, and counts nothing")
    func confirmRewardLapsed() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        _ = try await session.buyProduct(identifier: StoreProducts.legacyMonthly, options: [daysAgo(70, .cancelImmediately)])
        rig.source.productsOverride = { [] }   // the reward's product is not in `products`
        let entitlements = rig.make()
        await moneyRefresh(entitlements) { entitlements.access == .locked }
        #expect(entitlements.products.isEmpty)
        rig.source.hideEntitlements = true    // StoreKit's list lags: only the floor can unlock
        Usage.shared.beginSession(cold: false)
        let keys = ["purchase.monthly.success", "purchase.monthly.started", "purchase.viaOfferCode", "firstPaid.monthly"]
        let before = sharedCounts(keys)
        var sent: Set<Product.PurchaseOption> = []
        var bought = ""
        let offer = RewardOffer(months: 1, productId: StoreProducts.legacyMonthly, offerId: "give_1_299", jws: "a.b.c")
        let session = session
        let outcome = await entitlements.confirmReward(answer: offer) { product, options in
            sent = options
            bought = product.id
            let transaction = try await session.buyProduct(identifier: product.id, options: [.promotionalOffer(id: "give_1_299")])
            return .success(.verified(transaction))
        }
        #expect(outcome == .confirmed)
        #expect(bought == StoreProducts.legacyMonthly)
        var expected = AdEvents.purchaseOptions()
        expected.formUnion(Product.PurchaseOption.promotionalOffer("give_1_299", compactJWS: "a.b.c"))
        #expect(sent == expected)
        #expect(sent.count > AdEvents.purchaseOptions().count)
        #expect(isTrialPlan(entitlements.access) == false)
        #expect(sharedCounts(keys) == before)
        #expect(rig.counts.isEmpty)
        #expect(rig.sink.events.isEmpty)
        #expect(rig.payment.marker == nil)
    }

    @Test("Referral: a confirm that the person cancels, that waits, or that fails changes nothing")
    func confirmRewardNotConfirmed() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        let entitlements = rig.make()
        await moneyRefresh(entitlements) { entitlements.access == .locked }
        let offer = RewardOffer(months: 1, productId: StoreProducts.monthly, offerId: "give_1_100b", jws: "a.b.c")
        let cancelled = await entitlements.confirmReward(answer: offer) { _, _ in .userCancelled }
        let pending = await entitlements.confirmReward(answer: offer) { _, _ in .pending }
        let cancelThrown = await entitlements.confirmReward(answer: offer) { _, _ in throw StoreKitError.userCancelled }
        let failed = await entitlements.confirmReward(answer: offer) { _, _ in throw URLError(.notConnectedToInternet) }
        var unknown = offer
        unknown.productId = "com.cloudfull.app.unlock.monthly.nothing"
        var asked = false
        let noProduct = await entitlements.confirmReward(answer: unknown) { _, _ in
            asked = true
            return .userCancelled
        }
        #expect(cancelled == .cancelled)
        #expect(pending == .pending)
        #expect(cancelThrown == .cancelled)
        #expect(failed == .failed)
        #expect(noProduct == .failed)
        #expect(!asked)
        #expect(entitlements.access == .locked)
        #expect(!entitlements.askToBuyPending)
    }

    // MARK: After the return from Apple's page

    @Test("Referral: no tap, or a tap older than an hour, is not polled")
    func pollNeedsAFreshTap() async {
        defer { tearDown() }
        let rig = MoneyRig()
        let entitlements = rig.make()
        var asks = 0
        let none = await entitlements.pollAfterRedeem(times: [0]) { asks += 1; return true }
        RedeemPending.save(source: nil, at: Date().addingTimeInterval(-3700), defaults: rig.defaults)
        let old = await entitlements.pollAfterRedeem(times: [0]) { asks += 1; return true }
        #expect(none == .nothing)
        #expect(old == .nothing)
        #expect(asks == 0)
    }

    @Test("Referral: a read of StoreKit that hangs ends the check, so a later check is not refused")
    func pollEndsWhenTheReadHangs() async {
        defer { tearDown() }
        let rig = MoneyRig()
        RedeemPending.save(source: nil, defaults: rig.defaults)
        let entitlements = rig.make()
        await moneyRefresh(entitlements) { entitlements.access == .locked }
        rig.source.holdFirstAppTransaction = true
        var first: Entitlements.RedeemPoll?
        let poll = Task { first = await entitlements.pollAfterRedeem(times: [0], readLimit: 0.3) }
        for _ in 0..<60 where first == nil { try? await Task.sleep(for: .milliseconds(100)) }
        #expect(rig.source.isHolding, "the read did not hang, so this run proves nothing")
        #expect(first == .nothing, "the check did not end")
        // The read still hangs. The next check waits for it again: it is not refused at once.
        if first != nil {
            let start = Date()
            let second = await entitlements.pollAfterRedeem(times: [0], readLimit: 0.3)
            #expect(second == .nothing)
            #expect(Date().timeIntervalSince(start) >= 0.3, "the first check still holds the flag")
        }
        rig.source.releaseHeld()
        await poll.value
        var asks = 0
        _ = await entitlements.pollAfterRedeem(times: [0]) { asks += 1; return false }
        #expect(asks == 1)
    }

    @Test("Referral: the poll stops as soon as the free month is there")
    func pollSeesTheMonth() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        SavedClaim.save(code: "K7MWP4XR", status: "added", defaults: rig.defaults)
        RedeemPending.save(source: .onboardingEnd, defaults: rig.defaults)
        let entitlements = rig.make()
        await moneyRefresh(entitlements) { entitlements.access == .locked }
        var asks = 0
        let session = session
        let outcome = await entitlements.pollAfterRedeem(times: [0, 1, 2, 4, 8]) {
            asks += 1
            if asks == 1 { _ = try? await session.buyProduct(identifier: StoreProducts.monthly, options: [friendCode]) }
            return false
        }
        #expect(outcome == .started)
        #expect(asks < 5)
        #expect(rig.joinedCalls == 1)
        #expect(RedeemPending.current(defaults: rig.defaults) == nil)
    }

    @Test("Referral: in the free week the poll answers set when the next bill carries the friend's code")
    func pollSeesTheQueuedCode() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        _ = try await session.buyProduct(identifier: StoreProducts.monthly)
        RedeemPending.save(source: nil, defaults: rig.defaults)
        let entitlements = rig.make()
        await moneyRefresh(entitlements) { entitlements.access.isUnlocked }
        _ = try await session.buyProduct(identifier: StoreProducts.monthly, options: [friendCode])
        let outcome = await entitlements.pollAfterRedeem(times: [0, 1, 2, 4, 8])
        #expect(outcome == .set)
        #expect(RedeemPending.current(defaults: rig.defaults) == nil)
    }

    @Test("Referral: the poll answers set when our server says so, and nothing when nothing changes")
    func pollServerAnswer() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        RedeemPending.save(source: nil, defaults: rig.defaults)
        let entitlements = rig.make()
        await moneyRefresh(entitlements) { entitlements.access == .locked }
        var asks = 0
        let quiet = await entitlements.pollAfterRedeem(times: [0, 0.1, 0.2]) { asks += 1; return false }
        #expect(quiet == .nothing)
        #expect(asks == 3)
        #expect(RedeemPending.current(defaults: rig.defaults) != nil)
        // A locked person is never "set": the poll goes on to its end.
        let saidLocked = await entitlements.pollAfterRedeem(times: [0, 0.1, 0.2]) { asks += 1; return true }
        #expect(saidLocked == .nothing)
        #expect(asks == 6)
        #expect(RedeemPending.current(defaults: rig.defaults) != nil)
        _ = try await session.buyProduct(identifier: StoreProducts.monthly)
        await moneyRefresh(entitlements) { entitlements.access.isUnlocked }
        let said = await entitlements.pollAfterRedeem(times: [0, 0.1, 0.2]) { asks += 1; return true }
        #expect(said == .set)
        #expect(asks == 7)
        #expect(RedeemPending.current(defaults: rig.defaults) == nil)
    }

    @Test("WI5-3: a check that finds the money code busy does not use up the tap, and reads StoreKit after it")
    func checkAfterACutOffCheck() async {
        defer { tearDown() }
        let rig = MoneyRig()
        let entitlements = rig.make()
        await moneyRefresh(entitlements) { entitlements.access == .locked }
        let h = ReferralHarness()
        h.defaults = rig.defaults
        h.realMoney = entitlements
        h.now = Date()
        h.redeemLimit = 0.6
        let store = await h.ready()
        _ = await store.submit(text: "K7MWP4XR", source: .typed)
        #expect(await store.startFreeMonth(source: nil) == .opened)
        let first = RedeemPending.current(defaults: rig.defaults)?.at
        // The first check is cut off at the limit, its read still hangs.
        rig.source.holdFirstAppTransaction = true
        await store.pollRedeem()
        #expect(rig.source.isHolding, "the read did not hang, so this run proves nothing")
        store.priceVisitEnded()
        h.now += 1
        #expect(await store.startFreeMonth(source: nil) == .opened)
        await store.pollRedeem()
        #expect(!store.offerFellBack, "no read, so no answer")
        #expect(rig.defaults.object(forKey: "referral.checkedTap") as? Date == first)
        #expect(!store.isRedeeming)
        // The read ends during the next check: that check waits for it, then reads StoreKit itself.
        let release = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            rig.source.releaseHeld()
        }
        let start = Date()
        await store.pollRedeem()
        await release.value
        #expect(Date().timeIntervalSince(start) >= 0.3)
        #expect(rig.defaults.object(forKey: "referral.checkedTap") as? Date != first)
        #expect(store.offerFellBack, "StoreKit was read and had nothing")
    }

    // MARK: Gate G2

    private func moneyVerified(_ result: VerificationResult<Transaction>) throws -> Transaction {
        struct Unverified: Error {}
        guard case .verified(let transaction) = result else { throw Unverified() }
        return transaction
    }

    private func moneyEvents(_ paid: Transaction) -> [AdEvent] {
        let money = AdPurchase(kind: .monthly, price: paid.price, currencyCode: paid.currency?.identifier, storeKitTransaction: nil)
        return [.subscribed(money), .paid(money)]
    }

    @Test("Referral gate: a second poll while one runs does nothing")
    func pollRunsOnce() async {
        defer { tearDown() }
        let rig = MoneyRig()
        RedeemPending.save(source: nil, defaults: rig.defaults)
        let entitlements = rig.make()
        await moneyRefresh(entitlements) { entitlements.access == .locked }
        var asks = 0
        var secondAsks = 0
        var second: Entitlements.RedeemPoll?
        _ = await entitlements.pollAfterRedeem(times: [0, 0.1]) {
            asks += 1
            if asks == 1 {
                second = await entitlements.pollAfterRedeem(times: [0]) { secondAsks += 1; return false }
            }
            return false
        }
        #expect(second == .busy)
        #expect(secondAsks == 0)
        #expect(asks == 2)
    }

    @Test("Referral gate: an unlock from something else during the poll is not 'started'")
    func pollSeesAnotherUnlock() async {
        defer { tearDown() }
        let rig = MoneyRig()
        SavedClaim.save(code: "K7MWP4XR", status: "added", defaults: rig.defaults)
        RedeemPending.save(source: .onboardingEnd, defaults: rig.defaults)
        let entitlements = rig.make()
        await moneyRefresh(entitlements) { entitlements.access == .locked }
        var asks = 0
        let session = session
        let outcome = await entitlements.pollAfterRedeem(times: [0, 1, 2, 4, 8]) {
            asks += 1
            if asks == 1 { _ = try? await session.buyProduct(identifier: StoreProducts.lifetime) }
            return false
        }
        #expect(entitlements.access == .lifetime)
        #expect(outcome == .nothing)
        #expect(asks < 5)
        #expect(rig.joinedCalls == 0)
        #expect(RedeemPending.current(defaults: rig.defaults) == nil)
    }

    @Test("Referral gate: a confirm that gives back an old, ended transaction does not unlock")
    func confirmRewardOldTransaction() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        let old = try await session.buyProduct(identifier: StoreProducts.legacyMonthly, options: [daysAgo(70, .cancelImmediately)])
        let entitlements = rig.make()
        await moneyRefresh(entitlements) { entitlements.access == .locked }
        let offer = RewardOffer(months: 1, productId: StoreProducts.legacyMonthly, offerId: "give_1_299", jws: "a.b.c")
        let outcome = await entitlements.confirmReward(answer: offer) { _, _ in .success(.verified(old)) }
        #expect(outcome == .failed)   // Apple said success, with a period that ended: nothing opened
        #expect(entitlements.access == .locked)
        await entitlements.refresh()
        #expect(entitlements.access == .locked)
    }

    @Test("Referral gate: with a DEBUG access value, a code month and a confirm end the override")
    func codeMonthAndConfirmEndOverride() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        SavedClaim.save(code: "K7MWP4XR", status: "added", defaults: rig.defaults)
        let entitlements = rig.make(extraArguments: ["-cloudfull-access=none"])
        await moneyRefresh(entitlements) { entitlements.access == .locked }
        let start = try await session.buyProduct(identifier: StoreProducts.monthly, options: [friendCode])
        await entitlements.handle(try await moneyResult(start.id))
        await moneyRefresh(entitlements) { entitlements.access.isUnlocked }
        #expect(entitlements.access.isUnlocked)

        session.clearTransactions()
        let lapsed = MoneyRig()
        _ = try await session.buyProduct(identifier: StoreProducts.legacyMonthly, options: [daysAgo(70, .cancelImmediately)])
        let sharer = lapsed.make(extraArguments: ["-cloudfull-access=none"])
        await moneyRefresh(sharer) { sharer.access == .locked }
        let offer = RewardOffer(months: 1, productId: StoreProducts.legacyMonthly, offerId: "give_1_299", jws: "a.b.c")
        let session = session
        let outcome = await sharer.confirmReward(answer: offer) { product, _ in
            let transaction = try await session.buyProduct(identifier: product.id, options: [.promotionalOffer(id: "give_1_299")])
            return .success(.verified(transaction))
        }
        #expect(outcome == .confirmed)
        #expect(sharer.access.isUnlocked)
    }

    @Test("Referral gate: the entitlement read on a new install counts nothing; a claim saved later joins")
    func backstopNeedsProof() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        _ = try await session.buyProduct(identifier: StoreProducts.monthly, options: [friendCode])
        await finishEverything()
        let entitlements = rig.make()
        await moneyRefresh(entitlements) { entitlements.access.isUnlocked }
        await entitlements.refresh()
        #expect(rig.counts.isEmpty)
        #expect(rig.joined == nil)
        #expect(rig.sink.events.isEmpty)

        SavedClaim.save(code: "K7MWP4XR", status: "added", defaults: rig.defaults)
        await entitlements.refresh()
        await entitlements.refresh()
        #expect(rig.counts == codeKeys(owner: "noToken"))
        #expect(rig.joined == "1")
        #expect(rig.joinedCalls == 1)
    }

    @Test("Referral gate: a month that the listener counted 'elsewhere' joins a later claim, with no second count")
    func countedThenJoined() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        let entitlements = rig.make()
        let start = try await session.buyProduct(identifier: StoreProducts.monthly, options: [friendCode])
        await entitlements.handle(try await moneyResult(start.id))
        #expect(rig.joined == nil)
        SavedClaim.save(code: "K7MWP4XR", status: "added", defaults: rig.defaults)
        await moneyRefresh(entitlements) { rig.joinedCalls > 0 }
        #expect(rig.counts == codeKeys(owner: "noToken"))
        #expect(rig.joined == "1")
        #expect(rig.joinedCalls == 1)
    }

    @Test("Referral gate: the code month was finished on another device; the paid plan finds it", arguments: ["added", "paid"])
    func paidPlanFindsTheCodeMonth(claimStatus: String) async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        SavedClaim.save(code: "K7MWP4XR", status: claimStatus, defaults: rig.defaults)
        _ = try await session.buyProduct(identifier: StoreProducts.monthly, options: [daysAgo(40), friendCode])
        let paid = try moneyVerified(try await moneyTransaction { $0.reason == .renewal && $0.offerKind == .paid })
        await finishEverything()
        let entitlements = rig.make()
        await moneyRefresh(entitlements) { rig.payment.marker != nil }
        await entitlements.refresh()
        #expect(rig.payment.marker == String(paid.id))
        #expect(rig.sink.events == moneyEvents(paid))
        #expect(rig.joined == "1")
        #expect(CodePlans.contains(paid.originalID, defaults: rig.defaults))
    }

    /// A code month that ended with auto-renew off, so that the plan can be turned on again with no token:
    /// Apple writes a purchase. The 7 free days are used first, as the test store would else give them again.
    private func endedCodeMonth(daysAgo days: Double) async throws -> VerificationResult<Transaction> {
        _ = try await session.buyProduct(identifier: StoreProducts.monthly, options: [daysAgo(days + 30, .cancelImmediately)])
        _ = try await session.buyProduct(identifier: StoreProducts.monthly, options: [daysAgo(days, .cancelImmediately), friendCode])
        return try await moneyTransaction { $0.offerKind == .codeFree }
    }

    @Test("Referral gate: the first $1 as a purchase (plan turned on again) is this install's first payment")
    func resubscribeAfterCodeMonth() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        SavedClaim.save(code: "K7MWP4XR", status: "added", defaults: rig.defaults)
        let month = try await endedCodeMonth(daysAgo: 32)
        rig.source.hideEntitlements = true   // the listener path alone
        let entitlements = rig.make()
        await entitlements.handle(month)
        let again = try await session.buyProduct(identifier: StoreProducts.monthly)
        #expect(again.reason == .purchase)
        #expect(again.offerKind == .paid)
        #expect(again.appAccountToken == nil)
        #expect(again.originalID == (try moneyVerified(month)).originalID)
        await entitlements.handle(try await moneyResult(again.id))
        #expect(rig.payment.marker == String(again.id))
        #expect(rig.sink.events == moneyEvents(again))

        try session.forceRenewalOfSubscription(productIdentifier: StoreProducts.monthly)
        let renewal = try await moneyTransaction { $0.reason == .renewal && $0.offerKind == .paid && $0.id > again.id }
        await entitlements.handle(renewal)
        #expect(rig.payment.marker == String(again.id))
        #expect(rig.sink.events == moneyEvents(again))
    }

    @Test("Referral gate: the same purchase seen only by the entitlement read, days late")
    func resubscribeSeenByTheReadAlone() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        SavedClaim.save(code: "K7MWP4XR", status: "added", defaults: rig.defaults)
        let month = try await endedCodeMonth(daysAgo: 40)
        let again = try await session.buyProduct(identifier: StoreProducts.monthly, options: [daysAgo(5)])
        #expect(again.reason == .purchase)
        let charge = try await moneyResult(again.id)
        let entitlements = rig.make()
        await entitlements.finishUnfinishedTransaction(month)
        await entitlements.finishUnfinishedTransaction(charge)
        await moneyRefresh(entitlements) { rig.payment.marker != nil }
        await entitlements.refresh()
        #expect(rig.payment.marker == String(again.id))
        #expect(rig.sink.events == moneyEvents(again))
    }

    @Test("Referral gate: month and charge both left unfinished by a closed app: Subscribe and Paid once")
    func chargeAfterClosedApp() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        SavedClaim.save(code: "K7MWP4XR", status: "added", defaults: rig.defaults)
        _ = try await session.buyProduct(identifier: StoreProducts.monthly, options: [daysAgo(40), friendCode])
        let month = try await moneyTransaction { $0.offerKind == .codeFree }
        let charge = try await moneyTransaction { $0.reason == .renewal && $0.offerKind == .paid }
        let entitlements = rig.make()
        await entitlements.finishUnfinishedTransaction(month)
        await entitlements.finishUnfinishedTransaction(charge)
        await moneyRefresh(entitlements) { rig.payment.marker != nil }
        await entitlements.refresh()
        let paid = try moneyVerified(charge)
        #expect(rig.payment.marker == String(paid.id))
        #expect(rig.sink.events == moneyEvents(paid))
    }

    @Test("Referral gate: the charge heard before the month: Subscribe and Paid once")
    func chargeBeforeMonth() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        SavedClaim.save(code: "K7MWP4XR", status: "added", defaults: rig.defaults)
        _ = try await session.buyProduct(identifier: StoreProducts.monthly, options: [daysAgo(40), friendCode])
        let month = try await moneyTransaction { $0.offerKind == .codeFree }
        let charge = try await moneyTransaction { $0.reason == .renewal && $0.offerKind == .paid }
        let entitlements = rig.make()
        await entitlements.handle(charge)
        await entitlements.handle(month)
        await moneyRefresh(entitlements) { rig.payment.marker != nil }
        await entitlements.refresh()
        let paid = try moneyVerified(charge)
        #expect(rig.payment.marker == String(paid.id))
        #expect(rig.sink.events == moneyEvents(paid))
    }

    // MARK: Family Sharing

    @Test("Referral: isFamilyPlan is true when the plan comes only from Family Sharing")
    func familyPlanPublished() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        let source = SharedPlanSource()
        let entitlements = rig.make(source: source)
        await moneyRefresh(entitlements) { entitlements.isFamilyPlan }
        #expect(entitlements.access.isUnlocked)
        #expect(entitlements.isFamilyPlan)
        source.family = false
        await entitlements.refresh()
        #expect(!entitlements.isFamilyPlan)
    }
}

// MARK: - Second review of the money code

extension EntitlementsStoreKitTests {

    /// StoreKit's list of current entitlements can lag behind a purchase.
    private func waitCurrent(_ id: UInt64) async throws {
        let deadline = Date().addingTimeInterval(25)
        while Date() < deadline {
            for await result in Transaction.currentEntitlements {
                if case .verified(let transaction) = result, transaction.id == id { return }
            }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        Issue.record("The purchase never became a current entitlement")
    }

    /// A plan of a code whose free month ended, as this install saved it when the month started.
    private func savedEndedCodePlan(_ rig: MoneyRig, daysAgo days: Double) async throws -> Transaction {
        let month = try moneyVerified(try await endedCodeMonth(daysAgo: days))
        CodePlans.add(month.originalID, defaults: rig.defaults)
        rig.payment.note(month, kind: .monthly, tier: "100", source: nil, localPurchase: true, installToken: nil,
                         startsCodeMonth: true)
        var fact = AdPurchaseFact(month, kind: .monthly, localPurchase: true)
        fact.isPurchaseReason = true
        rig.events.rememberLateTrial(fact)
        await finishEverything()
        return month
    }

    @Test("Referral review: a code plan turned on again by another device's token is not this install's payment")
    func foreignTokenPurchaseOfCodePlan() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        SavedClaim.save(code: "K7MWP4XR", status: "added", defaults: rig.defaults)
        let month = try await endedCodeMonth(daysAgo: 32)
        let entitlements = rig.make()
        await entitlements.handle(month)
        let again = try await session.buyProduct(identifier: StoreProducts.monthly, options: [.appAccountToken(UUID())])
        #expect(again.reason == .purchase)
        await entitlements.handle(try await moneyResult(again.id))
        await moneyRefresh(entitlements) { entitlements.access.isUnlocked }
        #expect(rig.payment.marker == nil)
        #expect(rig.sink.events.isEmpty)
    }

    @Test("Referral review: a renewal with another device's token on an install with the claim: no events",
          arguments: ["listener", "read"])
    func foreignTokenRenewalOfCodePlan(path: String) async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        SavedClaim.save(code: "K7MWP4XR", status: "added", defaults: rig.defaults)
        _ = try await session.buyProduct(identifier: StoreProducts.monthly,
                                         options: [daysAgo(35), friendCode, .appAccountToken(UUID())])
        let month = try await moneyTransaction { $0.offerKind == .codeFree }
        let charge = try await moneyTransaction { $0.reason == .renewal && $0.offerKind == .paid }
        #expect(try moneyVerified(charge).appAccountToken != nil)
        rig.source.hideEntitlements = true
        let entitlements = rig.make()
        await entitlements.handle(month)
        #expect(CodePlans.contains(try moneyVerified(month).originalID, defaults: rig.defaults))
        if path == "listener" {
            await entitlements.handle(charge)
        } else {
            _ = await rig.live.currentEntitlements()
        }
        #expect(rig.payment.marker == nil)
        #expect(rig.sink.events.isEmpty)
    }

    @Test("Referral review: a purchase in the app, read before handlePurchase, 40 days after the code month: Paid and Subscribe once, with the paywall source")
    func readBeforeHandlePurchase() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        _ = try await savedEndedCodePlan(rig, daysAgo: 71)
        let again = try await session.buyProduct(identifier: StoreProducts.monthly, options: [.appAccountToken(rig.token)])
        #expect(again.reason == .purchase)
        try await waitCurrent(again.id)
        _ = await rig.live.currentEntitlements()   // the `.active` refresh
        // The two calls of `handlePurchase`.
        rig.payment.note(again, kind: .monthly, tier: "100", source: .onboardingEnd, localPurchase: true, installToken: nil)
        rig.events.purchased(AdPurchaseFact(again, kind: .monthly, localPurchase: true))
        #expect(rig.paymentCounts == ["firstPaid.monthly", "firstPaid.monthly.100", "firstPaid.monthly.from.onboardingEnd"])
        #expect(rig.sink.events == moneyEvents(again))
    }

    @Test("Referral review: a purchase in the app that a kill cut short is counted by the listener and by the unfinished list",
          arguments: ["listener", "unfinished"])
    func killedPurchaseOfCodePlan(path: String) async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        _ = try await savedEndedCodePlan(rig, daysAgo: 32)
        let again = try await session.buyProduct(identifier: StoreProducts.monthly, options: [.appAccountToken(rig.token)])
        let result = try await moneyResult(again.id)
        rig.source.hideEntitlements = true
        let entitlements = rig.make()
        if path == "listener" {
            await entitlements.handle(result)
        } else {
            // No suspension after `make` before this count: the listener of this instance has not started.
            await entitlements.finishUnfinishedTransaction(result)
        }
        #expect(rig.payment.marker == String(again.id))
        #expect(rig.sink.events == moneyEvents(again))
    }

    @Test("Referral review: first open on day 35, then a kill before the ad decision: the later Subscribe and Paid go out")
    func killAfterLateCodeMonth() async throws {
        defer { tearDown() }
        let rig = MoneyRig(decided: false)
        SavedClaim.save(code: "K7MWP4XR", status: "added", defaults: rig.defaults)
        _ = try await session.buyProduct(identifier: StoreProducts.monthly, options: [daysAgo(35), friendCode])
        let month = try await moneyTransaction { $0.offerKind == .codeFree }
        let charge = try moneyVerified(try await moneyTransaction { $0.reason == .renewal && $0.offerKind == .paid })
        var entitlements: Entitlements? = rig.make()
        await entitlements?.handle(month)
        entitlements = nil
        rig.killAdFacade()
        _ = await rig.live.currentEntitlements()   // before the decision: the charge waits with its trial
        rig.decide()
        _ = await rig.live.currentEntitlements()
        #expect(rig.sink.events == moneyEvents(charge))
        #expect(rig.defaults.object(forKey: "ads.heldCodeMonths") == nil)
    }

    @Test("Referral review: first open 1 hour after the redeem, then a kill: StartTrial, and later Subscribe and Paid")
    func killAfterFreshCodeMonth() async throws {
        defer { tearDown() }
        let rig = MoneyRig(decided: false)
        SavedClaim.save(code: "K7MWP4XR", status: "added", defaults: rig.defaults)
        let start = try await session.buyProduct(identifier: StoreProducts.monthly, options: [daysAgo(1.0 / 24), friendCode])
        var entitlements: Entitlements? = rig.make()
        await entitlements?.handle(try await moneyResult(start.id))
        entitlements = nil
        #expect(rig.sink.events.isEmpty)
        rig.killAdFacade()
        rig.decide()
        let trial = AdEvent.trialStarted(AdPurchase(kind: .monthly, price: 0, currencyCode: start.currency?.identifier,
                                                    storeKitTransaction: nil))
        #expect(rig.sink.events == [trial])
        try session.forceRenewalOfSubscription(productIdentifier: StoreProducts.monthly)
        let charge = try moneyVerified(try await moneyTransaction { $0.reason == .renewal && $0.offerKind == .paid })
        _ = await rig.live.currentEntitlements()
        #expect(rig.sink.events == [trial] + moneyEvents(charge))
    }

    @Test("Referral review: a locked person with the code in the queue is not 'set'; a current plan that a confirm gives back is 'confirmed'")
    func confirmRewardCurrentPlan() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        let current = try await session.buyProduct(identifier: StoreProducts.monthly)
        let entitlements = rig.make()
        await moneyRefresh(entitlements) { entitlements.access.isUnlocked }
        let offer = RewardOffer(months: 1, productId: StoreProducts.monthly, offerId: "give_1_100b", jws: "a.b.c")
        let outcome = await entitlements.confirmReward(answer: offer) { _, _ in .success(.verified(current)) }
        #expect(outcome == .confirmed)
    }

    @Test("Referral review: the first charge of a code plan, 5 days old, on the listener path alone")
    func oldChargeByListenerAlone() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        SavedClaim.save(code: "K7MWP4XR", status: "added", defaults: rig.defaults)
        _ = try await session.buyProduct(identifier: StoreProducts.monthly, options: [daysAgo(35), friendCode])
        let month = try await moneyTransaction { $0.offerKind == .codeFree }
        let charge = try await moneyTransaction { $0.reason == .renewal && $0.offerKind == .paid }
        rig.source.hideEntitlements = true
        let entitlements = rig.make()
        await entitlements.handle(month)
        await entitlements.handle(charge)
        let paid = try moneyVerified(charge)
        #expect(rig.payment.marker == String(paid.id))
        #expect(rig.sink.events == moneyEvents(paid))
    }

    @Test("Referral review: one refresh finds the code month behind a paid plan and credits the charge")
    func oneRefreshFindsTheCodeMonth() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        _ = try await session.buyProduct(identifier: StoreProducts.monthly, options: [daysAgo(35), friendCode])
        let paid = try moneyVerified(try await moneyTransaction { $0.reason == .renewal && $0.offerKind == .paid })
        await finishEverything()
        let entitlements = rig.make()
        await moneyRefresh(entitlements) { entitlements.access.isUnlocked }
        try await Task.sleep(nanoseconds: 1_000_000_000)   // the launch's own refresh is over
        await entitlements.refresh()
        #expect(rig.payment.marker == nil)
        SavedClaim.save(code: "K7MWP4XR", status: "added", defaults: rig.defaults)
        await entitlements.refresh()
        #expect(rig.payment.marker == String(paid.id))
        #expect(rig.sink.events == moneyEvents(paid))
    }

    @Test("Referral review: a normal purchase that the entitlement read sees before handlePurchase is not counted early")
    func normalPurchaseReadFirst() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        let bought = try await session.buyProduct(identifier: StoreProducts.monthly, options: [daysAgo(40, .cancelImmediately)])
        #expect(bought.offerKind == .introTrial)
        let paid = try await session.buyProduct(identifier: StoreProducts.monthly, options: [.appAccountToken(rig.token)])
        #expect(paid.reason == .purchase)
        #expect(paid.offerKind == .paid)
        try await waitCurrent(paid.id)
        _ = await rig.live.currentEntitlements()
        #expect(rig.payment.marker == nil)
        #expect(rig.paymentCounts.isEmpty)
        #expect(rig.sink.events.isEmpty)
    }

    @Test("Referral review: a code in the free week of an install before this one, whose token is on the week: joined, no StartTrial, no payment here")
    func codeInTheFreeWeekNewInstallForeignToken() async throws {
        defer { tearDown() }
        let rig = MoneyRig()
        SavedClaim.save(code: "K7MWP4XR", status: "added", defaults: rig.defaults)
        let earlier = UUID()
        _ = try await session.buyProduct(identifier: StoreProducts.monthly, options: [daysAgo(3), .appAccountToken(earlier)])
        let entitlements = rig.make()
        // A real month after the free week carries the week's token. The test store takes it from the purchase.
        _ = try await session.buyProduct(identifier: StoreProducts.monthly, options: [friendCode, .appAccountToken(earlier)])
        try session.forceRenewalOfSubscription(productIdentifier: StoreProducts.monthly)
        let month = try await moneyTransaction { $0.offerKind == .codeFree }
        let free = try moneyVerified(month)
        #expect(free.appAccountToken == earlier)
        await entitlements.handle(month)
        #expect(rig.joined == "1")
        #expect(rig.payment.knowsTrial(originalID: free.originalID))
        #expect(rig.adTrialEnd[String(free.originalID)] == free.expirationDate?.timeIntervalSince1970)
        #expect(rig.sink.events.isEmpty)
        try session.forceRenewalOfSubscription(productIdentifier: StoreProducts.monthly)
        let charge = try await moneyTransaction { $0.reason == .renewal && $0.offerKind == .paid }
        await entitlements.handle(charge)
        await moneyRefresh(entitlements) { entitlements.everPaid }
        // The accepted side effect: the charge carries the earlier install's token, so it is not credited here.
        #expect(try moneyVerified(charge).appAccountToken != nil)
        #expect(rig.payment.marker == nil)
        #expect(rig.sink.events.isEmpty)
    }

    @Test("Referral review: a free week that started here says 'joined' only for a claim or the friend's offer",
          arguments: ["other-code", "friend-month"])
    func joinedNeedsAFriend(offer: String) async throws {
        defer { tearDown() }
        // The app's store file has one code offer; a copy gets a second one.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        var config = try #require(try JSONSerialization.jsonObject(
            with: Data(contentsOf: root.appendingPathComponent("CloudfullTrial.storekit"))) as? [String: Any])
        var groups = try #require(config["subscriptionGroups"] as? [[String: Any]])
        for g in groups.indices {
            var plans = try #require(groups[g]["subscriptions"] as? [[String: Any]])
            for p in plans.indices {
                guard var offers = plans[p]["codeOffers"] as? [[String: Any]], var copy = offers.first else { continue }
                copy["referenceName"] = "other-code"
                copy["internalID"] = "F5D2D0FF"
                offers.append(copy)
                plans[p]["codeOffers"] = offers
            }
            groups[g]["subscriptions"] = plans
        }
        config["subscriptionGroups"] = groups
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("TwoCodes.storekit")
        try JSONSerialization.data(withJSONObject: config).write(to: file)
        let two = try SKTestSession(contentsOf: file)
        two.disableDialogs = true
        two.clearTransactions()
        defer { two.clearTransactions() }

        let rig = MoneyRig()
        let week = try await two.buyProduct(identifier: StoreProducts.monthly, options: [daysAgo(20, .cancelImmediately)])
        rig.payment.note(week, kind: .monthly, tier: "100", source: nil, localPurchase: true, installToken: nil)
        let entitlements = rig.make()
        let start = try await two.buyProduct(identifier: StoreProducts.monthly, options: [.codeOffer(referenceName: offer)])
        #expect(start.offer?.id == offer)
        await entitlements.handle(try await moneyResult(start.id))
        #expect(CodePlans.contains(start.originalID, defaults: rig.defaults))
        #expect(rig.joined == (offer == "friend-month" ? "1" : nil))
    }
}

/// The real store with one fixed lifetime entitlement, shared by the family or owned.
private final class SharedPlanSource: StoreFactsSource {
    private let fake = FakeStoreFactsSource()
    var family = true
    var canMakePayments: Bool { true }
    func appTransaction() async -> AppTransactionFacts? { await fake.appTransaction() }
    func currentEntitlements() async -> [EntitlementFact] {
        var fact = EntitlementFact(productID: StoreProducts.lifetime, expirationDate: nil, revocationDate: nil,
                                   isIntroOffer: false, renewalState: nil, gracePeriodExpiresAt: nil, willAutoRenew: nil)
        fact.isFamilyShared = family
        return [fact]
    }
    func subscriptionStatuses(for product: Product) async throws -> [Product.SubscriptionInfo.Status] { [] }
    func paymentHistory() async -> PaymentHistory { .empty }
    func products() async throws -> [Product] { try await fake.products() }
    func sync() async throws {}
    func isEligibleForIntroOffer(_ product: Product) async -> Bool { false }
}
