//
//  ReferralStringsTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// The words of "Give a month, get a month": each new key in the string catalog, the lines with a number, and the
/// keys that the server's lock screen messages name.
@Suite("ReferralStringsTests")
struct ReferralStringsTests {

    // MARK: Keys

    private static let languages = ["de", "es", "es-419", "fr", "it", "ja", "ko", "pt-BR", "zh-Hans", "zh-Hant"]

    /// The new keys of `ReferralCopy`.
    private static let appKeys = [
        "Give a month, get a month", "Give a friend 1 month free",
        "Questions about\nCloudfull or pricing?", "Got a link or code?\nUse it here.", "Enter code",
        "Your free month\nis ready to use.", "Code added", "Start my free month",
        "%lld friends paid!\nYour %lld months are free.", "%lld friends paid!\nYour month is free.",
        "A friend paid!\nYour month is free.", "Months added", "Month added",
        "Give a month,\nget a month", "Your friend gets 1 month free.\nWhen they pay, you get 1 month free too.",
        "Skip free money", "Share my link", "Give a friend\n1 month free", "You own Cloudfull for life. Thanks!",
        "Your family shares Cloudfull with you.", "Friends who joined", "Friends who paid", "Free months total",
        "I love Cloudfull and think you will too! It's a fun and heartwarming way to save on iCloud storage and relive memories with my friends",
        "Friends", "Got a link or code?", "Your %lld free months are ready", "Your free month is ready",
        "Tell me when a friend joins",
        "Add your link or code", "Link or code", "Add", "We can’t find this code. Check it and try again.",
        "This is your own code. Send it to a friend.", "This code is for new people only.",
        "No internet. Try again when you are online.", "That did not work. Try again in a minute.",
        "Your free month is ready when your free week ends.",
        "You already\nhave Cloudfull", "This gift is for new people.\nYou can give one too.",
        "%lld friends paid!", "A friend paid!", "Your next %lld months are free.", "Your next month is free.",
        "You get %lld more free months.\nThey come after this free month.",
        "You get one more free month.\nIt comes after this free month.",
        "You get %lld free months.\nThey come after your first paid month.",
        "You get one free month.\nIt comes after your first paid month.", "Confirm with Apple",
        "Your free month\nis added", "It starts after your free week.\nThen it is %@ a month.",
        "Know when\na friend joins?", "We send you a message when\na friend joins, and when they pay.",
        "No thanks", "Yes, tell me", "We send you a message when\na friend joins.",
        "Delete your link?", "Your link stops working, and free months that wait go away.",
    ]

    /// The `loc-key` and `title-loc-key` names that the server sends (spec 3.10). The ones that end in `.many` take
    /// one string argument; the others take none.
    private static let pushKeys = [
        "push.joined.title", "push.joined.body", "push.joined.thanks",
        "push.paid.title.one", "push.paid.title.many",
        "push.paid.body.one", "push.paid.body.many",
        "push.paid.body.waitsFree.one", "push.paid.body.waitsFree.many",
        "push.paid.body.waitsFirst.one", "push.paid.body.waitsFirst.many",
    ]

    // MARK: Catalog

    private var projectRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    private func catalog() throws -> [String: Any] {
        let data = try Data(contentsOf: projectRoot.appendingPathComponent("Cloudfull/Localizable.xcstrings"))
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try #require(root["strings"] as? [String: Any])
    }

    private func value(_ localizations: [String: Any], _ language: String) -> String? {
        ((localizations[language] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String
    }

    private func specifiers(_ text: String) -> [String] {
        let regex = try? NSRegularExpression(pattern: "%(?:\\d+\\$)?(?:@|lld)")
        let range = NSRange(text.startIndex..., in: text)
        let found = regex?.matches(in: text, range: range).compactMap { Range($0.range, in: text).map { String(text[$0]) } } ?? []
        // `%1$@` and `%@` are the same placeholder: a translation may number them to reorder.
        return found.map { $0.replacingOccurrences(of: "\\d+\\$", with: "", options: .regularExpression) }.sorted()
    }

    private func lineBreaks(_ text: String) -> Int { text.filter { $0 == "\n" }.count }

    @Test("Every new key has a comment and ten translations, with the same placeholders and line breaks")
    func catalogHasEveryKey() throws {
        let strings = try catalog()
        let keys = Self.appKeys + Self.pushKeys
        #expect(Set(keys).count == keys.count)
        for key in keys {
            let entry = try #require(strings[key] as? [String: Any], "missing key \(key)")
            #expect((entry["comment"] as? String)?.isEmpty == false, "\(key): no comment")
            let localizations = try #require(entry["localizations"] as? [String: Any], "\(key): no localizations")
            // The English words are the key, except where the key is a name (push) or the places are numbered.
            let english = value(localizations, "en") ?? key
            for language in Self.languages {
                let found = try #require(value(localizations, language), "\(key): no \(language)")
                #expect(!found.isEmpty, "\(key) \(language): empty")
                #expect(found == found.trimmingCharacters(in: .whitespacesAndNewlines), "\(key) \(language): stray space")
                #expect(specifiers(found) == specifiers(english), "\(key) \(language): placeholders \(specifiers(found))")
                #expect(lineBreaks(found) == lineBreaks(english), "\(key) \(language): line breaks")
            }
        }
    }

    @Test("Every line of ReferralCopy is a key of this list, with the comment of the catalog")
    func copyFileAndCatalogAgree() throws {
        let strings = try catalog()
        let source = try String(contentsOf: projectRoot.appendingPathComponent("Cloudfull/Referral/ReferralCopy.swift"),
                                encoding: .utf8)
        let regex = try NSRegularExpression(pattern: #"String\(localized: "((?:[^"\\]|\\.)*)", comment: "((?:[^"\\]|\\.)*)"\)"#)
        var found: [String] = []
        for match in regex.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
            let literal = try #require(Range(match.range(at: 1), in: source).map { String(source[$0]) })
            let comment = try #require(Range(match.range(at: 2), in: source).map { String(source[$0]) })
            let key = literal
                .replacingOccurrences(of: #"\\\((friends|months)\)"#, with: "%lld", options: .regularExpression)
                .replacingOccurrences(of: "\\(price)", with: "%@")
                .replacingOccurrences(of: "\\n", with: "\n")
            let entry = try #require(strings[key] as? [String: Any], "not in the catalog: \(key)")
            let written = comment.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
            #expect(entry["comment"] as? String == written, "\(key): the two comments differ")
            found.append(key)
        }
        #expect(Set(found) == Set(Self.appKeys), "only in the file: \(Set(found).subtracting(Self.appKeys)), only in the list: \(Set(Self.appKeys).subtracting(found))")
    }

    // MARK: The lock screen keys

    @Test("Each push key of the server is kept by hand, has English words and takes the server's arguments")
    func pushKeys() throws {
        let strings = try catalog()
        for key in Self.pushKeys {
            let entry = try #require(strings[key] as? [String: Any], "missing push key \(key)")
            // No code names these keys, so Xcode must not mark them as stale.
            #expect(entry["extractionState"] as? String == "manual", "\(key)")
            let localizations = try #require(entry["localizations"] as? [String: Any])
            let english = try #require(value(localizations, "en"), "\(key): no English words")
            #expect(specifiers(english) == (key.hasSuffix(".many") ? ["%@"] : []), "\(key): \(english)")
        }
    }

    @Test("The built app has each new key in all eleven languages")
    func builtAppHasEveryKey() throws {
        for language in Self.languages + ["en"] {
            let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"), "no \(language).lproj")
            let bundle = try #require(Bundle(path: path))
            // English words that are the key are not written to the English table.
            let keys = language == "en" ? Self.pushKeys : Self.appKeys + Self.pushKeys
            for key in keys {
                #expect(bundle.localizedString(forKey: key, value: "?missing?", table: nil) != "?missing?",
                        "\(language): \(key)")
            }
        }
    }

    // MARK: Lines with a number

    private func expectLines(friends: Int, months: Int, title: String, body: String, card: String, check: String,
                             sourceLocation: SourceLocation = #_sourceLocation) {
        let ready = ReferralRewardCard.ready(friends: friends, months: months)
        #expect(ReferralCopy.Reward.title(for: ready) == title, sourceLocation: sourceLocation)
        #expect(ReferralCopy.Reward.body(for: ready) == body, sourceLocation: sourceLocation)
        #expect(ReferralCopy.Price.friendPaidCard(friends: friends, months: months) == card, sourceLocation: sourceLocation)
        #expect(ReferralCopy.Price.addedCheck(months: months) == check, sourceLocation: sourceLocation)
    }

    @Test("One friend, one month")
    func oneFriend() {
        expectLines(friends: 1, months: 1, title: "A friend paid!", body: "Your next month is free.",
                    card: "A friend paid!\nYour month is free.", check: "Month added")
    }

    @Test("Three friends, three months")
    func threeFriendsThreeMonths() {
        expectLines(friends: 3, months: 3, title: "3 friends paid!", body: "Your next 3 months are free.",
                    card: "3 friends paid!\nYour 3 months are free.", check: "Months added")
    }

    @Test("Four friends, three months in this confirm: the title counts friends, the body counts months")
    func fourFriendsThreeMonths() {
        expectLines(friends: 4, months: 3, title: "4 friends paid!", body: "Your next 3 months are free.",
                    card: "4 friends paid!\nYour 3 months are free.", check: "Months added")
    }

    @Test("Three friends, one month (spec 16): many friends, the words for one month")
    func threeFriendsOneMonth() {
        expectLines(friends: 3, months: 1, title: "3 friends paid!", body: "Your next month is free.",
                    card: "3 friends paid!\nYour month is free.", check: "Month added")
    }

    @Test("One new friend and two months: the price screen never says \"1 friends\"")
    func oneFriendTwoMonths() {
        expectLines(friends: 1, months: 2, title: "A friend paid!", body: "Your next 2 months are free.",
                    card: "2 friends paid!\nYour 2 months are free.", check: "Months added")
    }

    @Test("A month that waits (41, 41b) and the Settings row")
    func waitingMonths() {
        #expect(ReferralCopy.Reward.body(for: .waitsFree(friends: 1, months: 1))
                == "You get one more free month.\nIt comes after this free month.")
        #expect(ReferralCopy.Reward.body(for: .waitsFree(friends: 3, months: 3))
                == "You get 3 more free months.\nThey come after this free month.")
        #expect(ReferralCopy.Reward.body(for: .waitsFirstPayment(friends: 1, months: 1))
                == "You get one free month.\nIt comes after your first paid month.")
        #expect(ReferralCopy.Reward.body(for: .waitsFirstPayment(friends: 3, months: 3))
                == "You get 3 free months.\nThey come after your first paid month.")
        #expect(ReferralCopy.Reward.title(for: .waitsFirstPayment(friends: 3, months: 3)) == "3 friends paid!")
        #expect(ReferralCopy.Friends.readyRow(months: 1) == "Your free month is ready")
        #expect(ReferralCopy.Friends.readyRow(months: 3) == "Your 3 free months are ready")
    }

    @Test("The price comes in from StoreKit")
    func prices() {
        #expect(ReferralCopy.Price.priceLine(freeMonths: 1, price: "$1") == "1 month free then $1 / month")
        #expect(ReferralCopy.Price.priceLine(freeMonths: 3, price: "$1") == "3 months free then $1 / month")
        #expect(ReferralCopy.Added.body(price: "1 €") == "It starts after your free week.\nThen it is 1 € a month.")
    }

    // MARK: Lines by person and by result

    @Test("Each share variant has its own words")
    func shareVariants() {
        #expect(ReferralCopy.Share.title(for: .monthly) == "Give a month,\nget a month")
        #expect(ReferralCopy.Share.title(for: .owner) == "Give a friend\n1 month free")
        #expect(ReferralCopy.Share.title(for: .family) == "Give a friend\n1 month free")
        #expect(ReferralCopy.Share.body(for: .owner) == "You own Cloudfull for life. Thanks!")
        #expect(ReferralCopy.Share.body(for: .family) == "Your family shares Cloudfull with you.")
        #expect(ReferralCopy.Share.skipButton(for: .monthly) == "Skip free money")
        #expect(ReferralCopy.Share.skipButton(for: .owner) == "Skip")
        #expect(ReferralCopy.giftRow(earns: true) == "Give a month, get a month")
        #expect(ReferralCopy.giftRow(earns: false) == "Give a friend 1 month free")
    }

    @Test("The code box has the right line for each result")
    func codeBoxLines() {
        let lines: [(ReferralCodeResult, String?)] = [
            (.badCode, "We can’t find this code. Check it and try again."),
            (.noCode, "We can’t find this code. Check it and try again."),
            (.ownCode, "This is your own code. Send it to a friend."),
            (.hadPlan, "This code is for new people only."),
            (.offline, "No internet. Try again when you are online."),
            (.busy, "That did not work. Try again in a minute."),
            (.savedForLater, "Your free month is ready when your free week ends."),
            (.added(openAppleNow: true), nil),
            (.kept, nil),
        ]
        for (result, line) in lines {
            #expect(ReferralCopy.CodeBox.message(for: result) == line, "\(result)")
        }
    }
}
