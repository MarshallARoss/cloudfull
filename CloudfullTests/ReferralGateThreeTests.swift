//
//  ReferralGateThreeTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import StoreKit
import SwiftUI
import Foundation
@testable import Cloudfull

/// What the third review found (WI-1 to WI-5, G3O-4, G3O-8).
@Suite("ReferralGateThreeTests", .serialized)
@MainActor
struct ReferralGateThreeTests {
    private let code = "K7MWP4XR"

    /// A new person whose claim is good, after a new start: Apple's address is no longer in memory.
    private func restartedFriend(_ h: ReferralHarness) async -> ReferralStore {
        _ = await (await h.ready()).submit(text: code, source: .typed)
        let store = h.store()
        #expect(store.priceState == .codeAdded)
        return store
    }

    /// A person whose plan ended, with one month ready.
    private func lapsedSharer(_ h: ReferralHarness) async -> ReferralStore {
        h.money.referralPerson = .init(access: .locked, everPaid: true)
        h.defaults.set("TSHARERA", forKey: ReferralStore.Key.code)
        h.defaults.set(0, forKey: ReferralStore.Key.seenPaid)
        h.server.state = h.sharer(paid: 1, friends: 1, status: .ready, months: 1)
        h.server.rewardAnswer = .offer(.init(months: 1, productId: StoreProducts.monthly, offerId: "give_1_100b", jws: "a.b.c"))
        let store = await h.ready()
        #expect(store.priceState == .friendPaid(friends: 1, months: 1))
        return store
    }

    // MARK: WI-1, the person can always buy

    @Test("WI-1: a saved code and a server with a problem: the monthly offer comes back and the code stays")
    func offerComesBackAfterAFailedClaim() async {
        let h = ReferralHarness()
        let store = await restartedFriend(h)
        h.server.failure = .busy
        #expect(await store.startFreeMonth(source: nil) == .busy)
        #expect(PaywallReferral(store).state == .normal, "the monthly product must be for sale")
        #expect(store.claimCode == code)
        // The next price screen offers the free month again.
        h.server.failure = nil
        await store.priceScreenAppeared()
        #expect(store.priceState == .codeAdded)
    }

    @Test("WI-1: no connection: the monthly offer comes back, and the free month returns with the network")
    func offerComesBackOffline() async {
        let h = ReferralHarness()
        let store = await restartedFriend(h)
        h.server.failure = .offline
        #expect(await store.startFreeMonth(source: nil) == .offline)
        #expect(store.priceState == .normal)
        h.server.failure = nil
        await store.networkCameBack()
        #expect(store.priceState == .codeAdded)
    }

    @Test("WI-1: the server says that the person had a plan: the free month is gone and the offers stay")
    func hadPlanDropsTheSavedClaim() async {
        let h = ReferralHarness()
        let store = await restartedFriend(h)
        h.server.claimAnswer = .hadPlan
        #expect(await store.startFreeMonth(source: nil) == .refused(.hadPlan))
        #expect(store.priceState == .normal)
        await store.priceScreenAppeared()
        #expect(store.priceState == .normal)
        #expect(SavedClaim.current(defaults: h.defaults) == nil)
    }

    @Test("WI-1: a friend paid and the reward call fails: the monthly offer comes back and the month stays")
    func lapsedServerFailure() async {
        let h = ReferralHarness()
        let store = await lapsedSharer(h)
        h.server.failure = .busy
        #expect(await store.confirm(purchase: ReferralHarness.purchase) == .busy)
        #expect(PaywallReferral(store).state == .normal)
        #expect(store.readyMonths == 1)
        h.server.failure = nil
        await store.priceScreenAppeared()
        #expect(store.priceState == .friendPaid(friends: 1, months: 1))
    }

    @Test("WI-1: Apple's purchase of the offer fails: the monthly offer comes back. A cancel keeps the free month")
    func lapsedAppleFailure() async {
        let h = ReferralHarness()
        let store = await lapsedSharer(h)
        h.money.confirmOutcome = .cancelled
        #expect(await store.confirm(purchase: ReferralHarness.purchase) == .cancelled)
        #expect(store.priceState == .friendPaid(friends: 1, months: 1))
        h.money.confirmOutcome = .failed
        #expect(await store.confirm(purchase: ReferralHarness.purchase) == .failed)
        #expect(store.priceState == .normal)
    }

    // MARK: WI-2, the switch off

    @Test("WI-2: a gift that is due, then the switch goes off: nothing of ours is due")
    func switchOffEndsWhatIsDue() async {
        let h = ReferralHarness()
        h.money.referralPerson = .init(access: FakeReferralMoney.paid, everPaid: true)
        let store = await h.ready()
        store.binWasEmptied(freedBytes: 10)
        store.shareFinished(activity: nil)
        #expect(store.isGiftDue && store.hasScreenDue)
        h.server.configData = Data(#"{"referral":false,"trialCode":false}"#.utf8)
        h.now += 13 * 3600
        await store.activate()
        #expect(!store.isOn)
        #expect(!store.isGiftDue, "Empty Bin must ask its rating question as before")
        #expect(!store.hasScreenDue, "the root layer must not look each second")
        #expect(!store.holdsRating)
    }

    // MARK: WI-3, a code that came by a link

    @Test("WI-3: a link's code sent from the box counts as a link, not as typed, and has no paste result")
    func linkCodeFromTheBox() async {
        let h = ReferralHarness()
        h.money.referralPerson = .init(access: FakeReferralMoney.trial())
        let store = await h.ready()
        _ = await store.submit(text: code, source: .link)
        #expect(h.server.claimCalls.map(\.source) == [.link])
        #expect(h.count("referral.code.source.link") == 1)
        #expect(h.count("referral.code.source.typed") == 0)
        #expect(!h.referralCounts.keys.contains { $0.hasPrefix("referral.paste.result") })
    }

    // MARK: WI-4, a screen that is up when the switch goes off

    @Test("WI-4: with the switch off, \"Add\" and \"Confirm with Apple\" send nothing")
    func switchOffSendsNothing() async {
        let h = ReferralHarness()
        let store = await h.ready()
        let sharerHarness = ReferralHarness()
        let sharer = await lapsedSharer(sharerHarness)
        for harness in [h, sharerHarness] {
            harness.server.configData = Data(#"{"referral":false,"trialCode":false}"#.utf8)
            harness.now += 13 * 3600
        }
        await store.networkCameBack()
        await sharer.networkCameBack()
        _ = await store.submit(text: code, source: .typed)
        _ = await sharer.confirm(purchase: ReferralHarness.purchase)
        #expect(h.server.claimCalls.isEmpty)
        #expect(sharerHarness.server.rewardCalls.isEmpty)
        #expect(sharerHarness.money.confirmed.isEmpty)
    }

    @Test("WI-4: a code box and a full screen that are up close when the switch goes off")
    func switchOffClosesWhatIsUp() async throws {
        let h = ReferralHarness()
        let store = await h.ready()
        let entitlements = Entitlements(source: FakeStoreFactsSource(), defaults: ReferralHarness.throwaway("off"))
        let cover = ReferralCover()
        var boxClosed = false
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first)
        let box = UIWindow(windowScene: scene)
        box.rootViewController = UIHostingController(
            rootView: Host(store: store, code: "", entitlements: entitlements, sendsAtOnce: false) { boxClosed = true })
        let layer = UIWindow(windowScene: scene)
        layer.rootViewController = UIHostingController(rootView: ReferralLayer(store: store, cover: cover))
        layer.isHidden = false
        box.makeKeyAndVisible()
        defer {
            box.isHidden = true
            layer.isHidden = true
        }
        cover.present(.alreadyHave)
        try await Task.sleep(for: .seconds(1))
        #expect(cover.isUp && !boxClosed, "both must be up before the switch goes off")
        h.server.configData = Data(#"{"referral":false,"trialCode":false}"#.utf8)
        h.now += 13 * 3600
        await store.networkCameBack()
        #expect(!store.isOn)
        for _ in 0..<50 where cover.isUp || !boxClosed { try await Task.sleep(for: .milliseconds(100)) }
        #expect(!cover.isUp, "the full screen stayed")
        #expect(boxClosed, "the code box stayed")
    }

    // MARK: WI-3, WI-5, G3O-7: the rules of the screens

    @Test("WI-3: the box knows how its text came in")
    func boxSource() {
        let link = CodeBoxRequest(code: code)
        #expect(CodeSheet.source(of: code, request: link, pasted: nil) == .link)
        #expect(CodeSheet.source(of: code, request: link, pasted: code) == .link)
        #expect(CodeSheet.source(of: "ABCDEFGH", request: link, pasted: nil) == .typed)
        #expect(CodeSheet.source(of: "ABCDEFGH", request: link, pasted: "ABCDEFGH") == .paste)
        #expect(CodeSheet.source(of: code, request: CodeBoxRequest(), pasted: nil) == .typed)
        #expect(CodeSheet.source(of: code, request: CodeBoxRequest(code: code, filledBy: .typed), pasted: nil) == .typed)
    }

    @Test("WI-5: content that scrolls closes on a long pull down that starts at its top, and on nothing else")
    func rewardSwipe() {
        let down = CGSize(width: 10, height: 200)
        #expect(RewardSwipe.closes(down, scrolls: true, startedAtTop: true, busy: false))
        #expect(!RewardSwipe.closes(down, scrolls: true, startedAtTop: false, busy: false))
        #expect(RewardSwipe.closes(down, scrolls: false, startedAtTop: false, busy: false))
        #expect(!RewardSwipe.closes(down, scrolls: true, startedAtTop: true, busy: true))
        #expect(!RewardSwipe.closes(CGSize(width: 0, height: 80), scrolls: true, startedAtTop: true, busy: false))
        #expect(!RewardSwipe.closes(CGSize(width: 0, height: -200), scrolls: true, startedAtTop: true, busy: false))
    }

    @Test("G3O-7: a completed share closes the screen, a cancel keeps it, and the question comes only when due")
    func shareScreenNext() {
        #expect(ShareScreenNext.after(shared: true, askDue: false) == .close)
        #expect(ShareScreenNext.after(shared: true, askDue: true) == .closeAndAsk)
        #expect(ShareScreenNext.after(shared: false, askDue: false) == .stay)
        #expect(ShareScreenNext.after(shared: false, askDue: true) == .stay)
    }

    @Test("G3O-5: the body of screen 43 names a payment only for people who earn a month")
    func pushAskBody() {
        #expect(ReferralCopy.PushAsk.body(earns: true) == "We send you a message when\na friend joins, and when they pay.")
        #expect(ReferralCopy.PushAsk.body(earns: false) == "We send you a message when\na friend joins.")
    }

    // MARK: The price becomes due while the code box is open (spec 16)

    @Test("The price is due while a link's code box is open: the box gives way and comes back with the code")
    func codeBoxGivesWayToThePrice() async throws {
        let h = ReferralHarness()
        let store = await h.ready()
        let entitlements = Entitlements(source: FakeStoreFactsSource(), defaults: ReferralHarness.throwaway("due"),
                                        launchArguments: ["-cloudfull-access=none"])
        await entitlements.refresh()
        #expect(entitlements.paywallRequest == nil)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(
            rootView: CodeSheet(store: store, request: CodeBoxRequest(code: code), entitlements: entitlements))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(500))
        #expect(store.route == nil)
        entitlements.presentOnboardingPaywall()
        #expect(entitlements.paywallRequest != nil)
        for _ in 0..<40 where store.route == nil { try await Task.sleep(for: .milliseconds(100)) }
        #expect(store.route == .codeBox(code: code, hadPlan: false, source: .link))
    }

    // MARK: G3O-13, the good answer of the free week

    /// The box as a sheet, and when it closed.
    private struct Host: View {
        let store: ReferralStore
        let code: String
        let entitlements: Entitlements
        var sendsAtOnce = true
        var tapsAddAgain = false
        var closeDelay = CodeSheet.closeDelay
        let closed: () -> Void
        @State private var shown = true

        var body: some View {
            Color.clear.sheet(isPresented: $shown, onDismiss: closed) {
                CodeSheet(store: store, request: CodeBoxRequest(code: code), entitlements: entitlements,
                          sendsAtOnce: sendsAtOnce, tapsAddAgain: tapsAddAgain, closeDelay: closeDelay)
            }
        }
    }

    @Test("G3O-13: after the good answer of the free week the box closes by itself, after about 2 seconds")
    func freeWeekAnswerClosesTheBox() async throws {
        let h = ReferralHarness()
        h.money.referralPerson = .init(access: FakeReferralMoney.trial(renews: false))
        let store = await h.ready()
        let entitlements = Entitlements(source: FakeStoreFactsSource(), defaults: ReferralHarness.throwaway("n9"))
        var closedAt: Date?
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(
            rootView: Host(store: store, code: code, entitlements: entitlements) { closedAt = Date() })
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let start = Date()
        for _ in 0..<80 where closedAt == nil { try await Task.sleep(for: .milliseconds(100)) }
        let took = try #require(closedAt).timeIntervalSince(start)
        #expect(took >= 2, "the line did not stay: \(took)")
        #expect(h.server.claimCalls.count == 1)
    }

    @Test("G3O-13: a tap on \"Add\" after the good answer of the free week closes the box and sends nothing")
    func tapOnAddAfterTheFreeWeekAnswer() async throws {
        let h = ReferralHarness()
        h.money.referralPerson = .init(access: FakeReferralMoney.trial(renews: false))
        let store = await h.ready()
        let entitlements = Entitlements(source: FakeStoreFactsSource(), defaults: ReferralHarness.throwaway("n9tap"))
        var closedAt: Date?
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first)
        let window = UIWindow(windowScene: scene)
        // The box does not close by itself in this test.
        window.rootViewController = UIHostingController(
            rootView: Host(store: store, code: code, entitlements: entitlements, tapsAddAgain: true,
                           closeDelay: .seconds(120)) { closedAt = Date() })
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        for _ in 0..<80 where closedAt == nil { try await Task.sleep(for: .milliseconds(100)) }
        #expect(closedAt != nil, "the tap did not close the box")
        #expect(h.server.claimCalls.count == 1, "the tap sent the code again")
    }

    // MARK: G3O-8, the saving band in every language

    private static let languages = ["en", "de", "es", "es-419", "fr", "it", "ja", "ko", "pt-BR", "zh-Hans", "zh-Hant"]

    @Test("G3O-8: the saving band has no markers and one heavy part that holds the price, in every language")
    func bandSentenceInEveryLanguage() throws {
        for language in Self.languages {
            let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"), "no \(language).lproj")
            let bundle = try #require(Bundle(path: path))
            for amount in ["$24", "US$\u{00A0}24", "\u{FFE5}3,600", "R$\u{00A0}132", "24\u{00A0}\u{20AC}", "\u{20A9}33,000",
                           "NT$790"] {
                let text = PaywallSavingBand.sentence(amount, bundle: bundle, locale: Locale(identifier: language))
                let plain = String(text.characters)
                #expect(!plain.contains("*"), "\(language) \(amount): \(plain)")
                let heavy = text.runs.filter { $0.font != nil }.map { String(text[$0.range].characters) }
                #expect(heavy.count == 1, "\(language) \(amount): \(heavy)")
                #expect(heavy.first?.contains(amount) == true, "\(language) \(amount): \(heavy)")
            }
        }
    }
}

extension EntitlementsStoreKitTests {

    @Test("Referral G3O-4: screen 15 of a person who had the $2.99 plan shows the $1 plan")
    func friendPaidCardNamesTheOneDollarPlan() async throws {
        defer { tearDown() }
        _ = try await session.buyProduct(identifier: StoreProducts.legacyMonthly, options: [
            .purchaseDate(Date().addingTimeInterval(-70 * 86_400), renewalBehavior: .cancelImmediately)])
        // "real": else Xcode's test store counts as unlocked.
        let entitlements = Entitlements(source: LiveStoreFactsSource(), defaults: ReferralHarness.throwaway("gate3"),
                                        launchArguments: ["-cloudfull-access=real"])
        let deadline = Date().addingTimeInterval(20)
        repeat {
            await entitlements.refresh()
            if entitlements.subscriptionStatus != nil, entitlements.everPaid { break }
            try? await Task.sleep(for: .milliseconds(300))
        } while Date() < deadline
        var old: String?
        if case .verified(let transaction)? = entitlements.subscriptionStatus?.transaction { old = transaction.productID }
        #expect(old == StoreProducts.legacyMonthly, "the test needs the old plan as the person's last plan")
        #expect(entitlements.access == .locked)

        for (state, expected) in [(ReferralPriceState.friendPaid(friends: 1, months: 1), StoreProducts.monthly),
                                  (.friendPaid(friends: 3, months: 3), StoreProducts.monthly)] {
            let view = PaywallView(source: .settings, entitlements: entitlements,
                                   preview: PaywallReferral(on: true, state: state))
            #expect(view.cardProductID == expected)
        }
    }
}
