//
//  ReferralUsageKeysTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// The approved analytics lines of the referral: each has a method and is in `ANALYTICS_DOC.md`.
@Suite("ReferralUsageKeysTests", .serialized)
@MainActor
struct ReferralUsageKeysTests {
    private func usage() -> Usage {
        let usage = Usage(defaults: ReferralHarness.throwaway("keys"))
        usage.beginSession(cold: false)
        return usage
    }

    private var doc: String {
        get throws {
            let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            return try String(contentsOf: root.appendingPathComponent("ANALYTICS_DOC.md"), encoding: .utf8)
        }
    }

    @Test("Every count key, by its method")
    func counts() {
        let u = usage()
        let before = u.current.counts
        u.referralGiftShown()
        u.referralSettingsOpened()
        u.referralShareTap(.gift); u.referralShareTap(.settings)
        u.referralShare(.messages); u.referralShare(.cancelled)
        u.referralSkip(.gift); u.referralSkip(.settings)
        u.referralPasteTap()
        for result in [Usage.ReferralPasteResult.good, .noCode, .badCode, .ownCode, .offline, .hadPlan] {
            u.referralPasteResult(result)
        }
        u.referralRewardShown(); u.referralRewardTaken(); u.referralRewardClosed(); u.referralRewardCancelled()
        for months in [1, 2, 3, 6, 12, 4, 0] { u.referralRewardMonths(months) }
        u.referralRewardWaits()
        u.referralCodeOpen(.paywall); u.referralCodeOpen(.settings)
        for source in [Usage.ReferralCodeSource.link, .paste, .typed] { u.referralCodeSource(source) }
        for answer in [Usage.ReferralPushAnswer.asked, .yes, .no, .off] { u.referralPush(answer) }
        u.notificationTap(.friendJoined); u.notificationTap(.friendPaid)
        u.referralHasAppShown()

        let added = u.current.counts.filter { before[$0.key] != $0.value }
        let expected = [
            "referral.gift.shown", "referral.settings.opened", "referral.share.tap.gift", "referral.share.tap.settings",
            "referral.share.messages", "referral.share.cancelled", "referral.skip.gift", "referral.skip.settings",
            "referral.paste.tap", "referral.paste.result.good", "referral.paste.result.noCode",
            "referral.paste.result.badCode", "referral.paste.result.ownCode", "referral.paste.result.offline",
            "referral.paste.result.hadPlan", "referral.reward.shown", "referral.reward.taken", "referral.reward.closed",
            "referral.reward.cancelled", "referral.reward.months.1", "referral.reward.months.2",
            "referral.reward.months.3", "referral.reward.months.6", "referral.reward.months.12", "referral.reward.waits",
            "referral.code.open.paywall", "referral.code.open.settings", "referral.code.source.link",
            "referral.code.source.paste", "referral.code.source.typed", "referral.push.asked", "referral.push.yes",
            "referral.push.no", "referral.push.off", "notificationTap.friendJoined", "notificationTap.friendPaid",
            "referral.hasApp.shown",
        ]
        #expect(Set(added.keys) == Set(expected))
        #expect(added.values.allSatisfy { $0 == 1 })
        #expect(u.current.facts["notificationKind"] == "friendPaid")
    }

    @Test("The six install facts")
    func facts() {
        let u = usage()
        u.referralJoined()
        u.referralFirstPaid()
        u.referralSharerFacts(joined: 5, paid: 3, monthsEarned: 3, monthsUsed: 1)
        for (key, value) in ["referral.joined": "1", "referral.firstPaid": "1", "referral.friendsJoined": "5",
                             "referral.friendsPaid": "3", "referral.monthsEarned": "3", "referral.monthsUsed": "1"] {
            #expect(u.installFact(key) == value, "\(key)")
            #expect(u.current.facts[key] == value, "\(key)")
        }
    }

    @Test("The first real monthly charge of a friend writes referral.firstPaid, and of nobody else")
    func firstPaid() {
        let other = usage()
        other.firstPaymentCount("firstPaid.monthly")
        #expect(other.installFact("referral.firstPaid") == nil)
        let friend = usage()
        friend.referralJoined()
        friend.firstPaymentCount("firstPaid.monthly.100")
        #expect(friend.installFact("referral.firstPaid") == nil)
        friend.firstPaymentCount("firstPaid.monthly")
        #expect(friend.installFact("referral.firstPaid") == "1")
        #expect(friend.current.counts["firstPaid.monthly"] == 1)
    }

    @Test("ANALYTICS_DOC.md names every referral key and fact")
    func documented() throws {
        let doc = try doc
        for key in [
            "referral.gift.shown", "referral.settings.opened", "referral.share.tap.<gift\\|settings>",
            "referral.share.<target>", "referral.skip.<gift\\|settings>", "referral.paste.tap",
            "referral.paste.result.<good\\|noCode\\|badCode\\|ownCode\\|offline\\|hadPlan>", "referral.reward.shown",
            "referral.reward.taken", "referral.reward.closed", "referral.reward.cancelled",
            "referral.reward.months.<1\\|2\\|3\\|6\\|12>", "referral.reward.waits",
            "referral.code.open.<paywall\\|settings>", "referral.code.source.<link\\|paste\\|typed>",
            "referral.push.<asked\\|yes\\|no\\|off>", "notificationTap.<friendJoined\\|friendPaid>",
            "referral.hasApp.shown", "referral.joined", "referral.firstPaid", "referral.friendsJoined",
            "referral.friendsPaid", "referral.monthsEarned", "referral.monthsUsed",
        ] {
            #expect(doc.contains("`\(key)`"), "\(key)")
        }
        #expect(doc.contains("The referral server is separate. Its records are never joined with this record."))
    }

    @Test("No code of a friend or of the person goes into the usage record")
    func noCodeInTheRecord() async {
        let h = ReferralHarness()
        h.money.referralPerson = .init(access: .locked)
        let store = await h.ready()
        _ = await store.submit(text: "K7MWP4XR", source: .typed)
        await store.handle(url: h.link("PQ4R7TWX"))
        h.money.referralPerson = .init(access: FakeReferralMoney.paid, everPaid: true)
        _ = await store.shareTapped(from: .settings)
        store.shareFinished(activity: nil)
        let record = "\(h.usage.current.counts) \(h.usage.current.facts)"
        for code in ["K7MWP4XR", "PQ4R7TWX", "TFAKECDE"] {
            #expect(!record.contains(code), "\(code)")
        }
    }
}
