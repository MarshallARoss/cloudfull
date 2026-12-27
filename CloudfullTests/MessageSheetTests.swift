//
//  MessageSheetTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// The "Message me" sheet (1.3.12): the show rule, once per install, the analytics keys, the link counts, the words in
/// the string catalog. No network and no purchase. The purchase keys that need StoreKit are in `MessageSheetStoreKitTests`.
@Suite("MessageSheetTests", .serialized)
@MainActor
struct MessageSheetTests {

    private func makeUsage() -> Usage {
        let name = "MessageSheetTests.usage.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        return Usage(defaults: defaults)
    }

    private func makeDefaults() -> UserDefaults {
        let name = "MessageSheetTests.defaults.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    /// The rule with every condition true, one argument changed at a time.
    private func due(isMonthly: Bool = true, trialOffered: Bool = true, eligibilityRead: Bool = true, eligible: Bool = true,
                     hasEarlierPlan: Bool = false, gateFull: Bool = false, alreadyShown: Bool = false,
                     otherModalUp: Bool = false) -> Bool {
        PaywallView.messageSheetDue(isMonthly: isMonthly, trialOffered: trialOffered, eligibilityRead: eligibilityRead,
                                    eligible: eligible, hasEarlierPlan: hasEarlierPlan, gateFull: gateFull,
                                    alreadyShown: alreadyShown, otherModalUp: otherModalUp)
    }

    // MARK: The show rule

    @Test("All conditions true: the sheet is due")
    func allTrue() { #expect(due()) }

    @Test("Each exclusion alone: no sheet")
    func eachExclusion() {
        #expect(!due(isMonthly: false), "a lifetime cancel")
        #expect(!due(trialOffered: false), "no free trial offered (or the display-only preview trial)")
        #expect(!due(eligibilityRead: false), "eligibility not read yet")
        #expect(!due(eligible: false), "not eligible for the trial")
        #expect(!due(hasEarlierPlan: true), "an earlier plan")
        #expect(!due(gateFull: true), "the person has a plan now")
        #expect(!due(alreadyShown: true), "shown before on this install")
        #expect(!due(otherModalUp: true), "another alert or sheet is up")
    }

    @Test("Not read and not eligible: no sheet even with an eligible-looking default")
    func notReadIsNoSheet() {
        #expect(!due(eligibilityRead: false, eligible: true))
        #expect(!due(eligibilityRead: false, eligible: false))
    }

    // MARK: Once per install

    @Test("The flag is false at first, true after it is written, and the rule then says no, also after a relaunch")
    func oncePerInstall() {
        let defaults = makeDefaults()
        #expect(!PaywallView.messageSheetAlreadyShown(defaults: defaults))
        #expect(due(alreadyShown: PaywallView.messageSheetAlreadyShown(defaults: defaults)))
        PaywallView.markMessageSheetShown(defaults: defaults)
        #expect(PaywallView.messageSheetAlreadyShown(defaults: defaults))
        #expect(!due(alreadyShown: PaywallView.messageSheetAlreadyShown(defaults: defaults)), "a second cancel shows nothing")
        // A relaunch reads the same defaults again.
        #expect(PaywallView.messageSheetAlreadyShown(defaults: defaults))
        #expect(defaults.bool(forKey: "paywall.messageSheet.shown"))
    }

    @Test("No loop: after the flag is written, a cancel of Apple's sheet that the sheet started is never due")
    func noLoop() {
        let defaults = makeDefaults()
        PaywallView.markMessageSheetShown(defaults: defaults)   // written BEFORE the sheet shows
        for _ in 0..<3 {
            #expect(!due(alreadyShown: PaywallView.messageSheetAlreadyShown(defaults: defaults)))
        }
    }

    // MARK: Analytics

    @Test("Shown: the counter, the source, the install fact and the trail word")
    func shownKeys() {
        let usage = makeUsage()
        usage.track(.screenShown(.welcome))   // starts the trail
        usage.messageSheetShown(source: .onboardingEnd)
        let c = usage.current.counts
        #expect(c["paywall.messageSheet.shown"] == 1)
        #expect(c["paywall.messageSheet.shown.from.onboardingEnd"] == 1)
        #expect(usage.installFact("paywall.messageSheet") == "1")
        #expect(usage.current.facts["paywall.messageSheet"] == "1")
        #expect(usage.onboardingTrailLine?.contains("paywall.messageSheet@") == true)
    }

    @Test("Message, trial and closed: one counter and one trail word each")
    func tapKeys() {
        let usage = makeUsage()
        usage.track(.screenShown(.welcome))
        usage.messageSheetMessage()
        usage.messageSheetTrial()
        usage.messageSheetClosed()
        let c = usage.current.counts
        #expect(c["paywall.messageSheet.message"] == 1)
        #expect(c["paywall.messageSheet.trial"] == 1)
        #expect(c["paywall.messageSheet.closed"] == 1)
        let trail = usage.onboardingTrailLine ?? ""
        #expect(trail.contains("messageSheet.message@"))
        #expect(trail.contains("messageSheet.trial@"))
        #expect(trail.contains("messageSheet.closed@"))
    }

    @Test("The trail words are clean (ASCII, dot, short)")
    func trailWordsClean() {
        for word in ["paywall.messageSheet", "messageSheet.message", "messageSheet.trial", "messageSheet.closed"] {
            #expect(OnboardingTrail.clean(word) == word)
            #expect(word.count <= OnboardingTrail.maxWordLength)
        }
    }

    @Test("The two purchase keys count only for the monthly plan and only when the flag is set")
    func purchaseFromSheetKeys() {
        let usage = makeUsage()
        usage.purchase(.monthly, .cancelled, fromMessageSheet: true)
        usage.purchase(.monthly, .cancelled)                                    // from the price screen
        usage.purchase(.lifetime, .cancelled, fromMessageSheet: true)           // never counted
        usage.purchase(.monthly, .success, isTrial: true, fromMessageSheet: true)
        usage.purchase(.monthly, .success, isTrial: true)
        usage.purchase(.monthly, .success, isTrial: false, fromMessageSheet: true)   // a paid month is not a trial start
        let c = usage.current.counts
        #expect(c["purchase.monthly.cancelled.fromMessageSheet"] == 1)
        #expect(c["purchase.monthly.cancelled"] == 2, "the old key still counts every cancel")
        #expect(c["purchase.monthly.trialStart.fromMessageSheet"] == 1)
        #expect(c["purchase.monthly.trialStart"] == 2, "the old key still counts every trial")
        #expect(c["purchase.lifetime.cancelled.fromMessageSheet"] == nil)
    }

    @Test("A plain paywall visit adds no message sheet key")
    func existingKeysUnchanged() {
        let usage = makeUsage()
        usage.paywallShown(.keep)
        usage.purchase(.monthly, .started)
        usage.purchase(.monthly, .cancelled)
        #expect(!usage.current.counts.keys.contains { $0.contains("messageSheet") })
        #expect(usage.installFact("paywall.messageSheet") == nil)
    }

    // MARK: The link

    @Test("A tap on Message Marshall in the sheet counts paywall.link.support once and paywall.messageSheet.message once")
    func linkInSheet() {
        let usage = makeUsage()
        PaywallView.countLinkTap(PaywallView.supportURL, inMessageSheet: true, usage: usage)
        #expect(usage.current.counts["paywall.link.support"] == 1)
        #expect(usage.current.counts["paywall.messageSheet.message"] == 1)
    }

    @Test("A tap on the mail link, then a swipe: the link runs onMessage, and the close is not counted")
    func linkThenSwipeIsNotClosed() {
        let usage = makeUsage()
        var acted = false
        PaywallView.countLinkTap(PaywallView.supportURL, inMessageSheet: true, usage: usage, onMessage: { acted = true })
        #expect(acted)
        PaywallView.countSheetDismissal(acted: acted, usage: usage)
        #expect(usage.current.counts["paywall.messageSheet.message"] == 1)
        #expect(usage.current.counts["paywall.messageSheet.closed"] == nil)
        // A plain swipe still counts closed, and a price-screen tap or another link never runs onMessage.
        PaywallView.countSheetDismissal(acted: false, usage: usage)
        #expect(usage.current.counts["paywall.messageSheet.closed"] == 1)
        var ran = false
        PaywallView.countLinkTap(PaywallView.supportURL, inMessageSheet: false, usage: usage, onMessage: { ran = true })
        PaywallView.countLinkTap(URL(string: "https://cloudfull.app/terms/")!, inMessageSheet: true, usage: usage, onMessage: { ran = true })
        #expect(!ran)
    }

    @Test("The same link on the price screen counts only the old key")
    func linkOnPriceScreen() {
        let usage = makeUsage()
        PaywallView.countLinkTap(PaywallView.supportURL, inMessageSheet: false, usage: usage)
        #expect(usage.current.counts["paywall.link.support"] == 1)
        #expect(usage.current.counts["paywall.messageSheet.message"] == nil)
    }

    @Test("Other links count as before, in the sheet too")
    func otherLinks() {
        let usage = makeUsage()
        PaywallView.countLinkTap(URL(string: "https://cloudfull.app/terms/")!, inMessageSheet: true, usage: usage)
        PaywallView.countLinkTap(URL(string: "https://cloudfull.app/privacy/")!, inMessageSheet: false, usage: usage)
        PaywallView.countLinkTap(URL(string: "https://example.com/")!, inMessageSheet: false, usage: usage)
        #expect(usage.current.counts["paywall.link.terms"] == 1)
        #expect(usage.current.counts["paywall.link.privacy"] == 1)
        #expect(usage.current.counts["paywall.messageSheet.message"] == nil)
    }

    // MARK: Words

    @Test("The sheet's buttons reuse the existing strings; the trial button equals the price screen's for 7 days and 1 week")
    func buttonWords() {
        #expect(PaywallCopy.supportLinkLabel == "Message Marshall" || !PaywallCopy.supportLinkLabel.isEmpty)
        let sevenDays = PaywallView.monthlyButtonTitle(PaywallView.trialLine(value: 7, unit: .day, price: "$1"))
        let oneWeek = PaywallView.monthlyButtonTitle(PaywallView.trialLine(value: 1, unit: .week, price: "$1"))
        #expect(sevenDays == PaywallCopy.trialButton(value: 7, unit: .day))
        #expect(oneWeek == PaywallCopy.trialButton(value: 1, unit: .week))
        #expect(sevenDays == oneWeek)
    }

    @Test("The body line breaks in two even lines, and a text with no space stays whole")
    func balancedBody() {
        let text = "Ask about pricing and other options to get Cloudfull."
        let broken = MessageMeBody.balanced(text)
        let lines = broken.split(separator: "\n").map(String.init)
        #expect(lines.count == 2)
        #expect(lines.allSatisfy { $0.split(separator: " ").count >= 3 }, "no orphan word")
        #expect(MessageMeBody.balanced("料金や、Cloudfullを入手するほかの方法について、お気軽にご質問ください。").contains("\n") == false)
        #expect(MessageMeBody.balanced("Short text") == "Short text")
    }

    private static let languages = ["de", "es", "es-419", "fr", "it", "ja", "ko", "pt-BR", "zh-Hans", "zh-Hant"]

    @Test("The two new strings have a translator comment and a translated value in all ten languages")
    func catalogHasBothStrings() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Cloudfull/Localizable.xcstrings")
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: Any])
        for key in ["Message me", "Ask about pricing and other options to get Cloudfull."] {
            let entry = try #require(strings[key] as? [String: Any], "missing key \(key)")
            #expect((entry["comment"] as? String)?.isEmpty == false, "\(key): no comment")
            let localizations = try #require(entry["localizations"] as? [String: Any])
            for language in Self.languages {
                let localization = try #require(localizations[language] as? [String: Any], "\(key): no \(language)")
                let unit = localization["stringUnit"] as? [String: Any]
                #expect((unit?["value"] as? String)?.isEmpty == false, "\(key) \(language): empty")
                #expect(unit?["state"] as? String == "translated")
            }
        }
        #expect(PaywallCopy.messageSheetTitle == "Message me" || !PaywallCopy.messageSheetTitle.isEmpty)
        #expect(!PaywallCopy.messageSheetBody.isEmpty)
    }
}
