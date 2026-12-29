//
//  ReferralCodeTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import Testing
@testable import Cloudfull

struct ReferralCodeTests {
    @Test func alphabetHas31CharactersWithoutLookAlikes() {
        #expect(ReferralCode.alphabet.count == 31)
        #expect(Set(ReferralCode.alphabet).count == 31)
        #expect(!ReferralCode.alphabet.contains { "01ILO".contains($0) })
    }

    @Test(arguments: [
        ("K7MWP4XR", "K7MWP4XR"),
        ("k7mwp4xr", "K7MWP4XR"),
        ("  K7MW P4XR \n", "K7MWP4XR"),
        ("k7mw\u{00A0}p4xr", "K7MWP4XR"),
        ("TXXXXXXX", "TXXXXXXX"),
    ])
    func readsACodeAlone(text: String, code: String) {
        #expect(ReferralCode.parse(text) == code)
    }

    @Test(arguments: [
        "https://get.cloudfull.app/f/K7MWP4XR",
        "http://get.cloudfull.app/f/K7MWP4XR",
        "get.cloudfull.app/f/K7MWP4XR",
        "HTTPS://GET.CLOUDFULL.APP/f/k7mwp4xr",
        "https://get.cloudfull.app/f/K7MWP4XR/",
        "https://get.cloudfull.app/f/K7MWP4XR?x=1#y",
        "  https://get.cloudfull.app/f/K7MWP4XR\n",
        "I love Cloudfull and think you will too! https://get.cloudfull.app/f/K7MWP4XR",
        "(https://get.cloudfull.app/f/K7MWP4XR).",
        "こちら https://get.cloudfull.app/f/K7MWP4XR です",
    ])
    func readsTheCodeOfALink(text: String) {
        #expect(ReferralCode.parse(text) == "K7MWP4XR")
    }

    @Test(arguments: [
        "", "   ", "hello world", "K7MWP4X", "K7MWP4XRR",
        // Characters that no code has.
        "K7MWP4X0", "K7MWP4X1", "K7MWP4XI", "K7MWP4XL", "K7MWP4XO",
        "K7MW-P4XR",
        // Letters outside ASCII that turn into ASCII in upper case.
        "K7MWP4X\u{017F}", "K7MWP4\u{FB00}",
        // Not our host, or not the friend path.
        "https://cloudfull.app/f/K7MWP4XR",
        "https://evil.com/f/K7MWP4XR",
        "https://get.cloudfull.app.evil.com/f/K7MWP4XR",
        "https://evilget.cloudfull.app/f/K7MWP4XR",
        "https://evil.com/get.cloudfull.app/f/K7MWP4XR",
        "https://get.cloudfull.app@evil.com/f/K7MWP4XR",
        "https://get.cloudfull.app/delete",
        "https://get.cloudfull.app/x/K7MWP4XR",
        "https://get.cloudfull.app/f/",
        "https://get.cloudfull.app/f/K7MWP4XRR",
        "https://get.cloudfull.app/f/K7MWP4XR/more",
        "https://get.cloudfull.app/f/K7MWP4XR-x",
        "https://get.cloudfull.app/f/K7MWP4XR%20",
    ])
    func refusesEverythingElse(text: String) {
        #expect(ReferralCode.parse(text) == nil)
    }

    @Test func linkOfACode() {
        #expect(ReferralCode.link(for: "k7mw p4xr")?.absoluteString == "https://get.cloudfull.app/f/K7MWP4XR")
        #expect(ReferralCode.link(for: "nothing") == nil)
    }
}

struct ReferralInboxTests {
    /// A private suite for each test, so no test reads the value of another one.
    private func store() -> (ReferralInbox, UserDefaults, String) {
        let name = "referral.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        return (ReferralInbox(defaults: defaults), defaults, name)
    }

    @Test func savesAndTakesOneTime() {
        let (inbox, defaults, name) = store()
        defer { defaults.removePersistentDomain(forName: name) }
        let at = Date(timeIntervalSince1970: 1_767_225_600)
        #expect(inbox.save(code: "k7mwp4xr", at: at))
        #expect(inbox.take() == ReferralInbox.Entry(code: "K7MWP4XR", savedAt: at))
        #expect(inbox.take() == nil)
    }

    @Test func theLastCodeWins() {
        let (inbox, defaults, name) = store()
        defer { defaults.removePersistentDomain(forName: name) }
        inbox.save(code: "K7MWP4XR", at: Date(timeIntervalSince1970: 1))
        inbox.save(code: "https://get.cloudfull.app/f/PQ4R7TWX", at: Date(timeIntervalSince1970: 2))
        #expect(inbox.take() == ReferralInbox.Entry(code: "PQ4R7TWX", savedAt: Date(timeIntervalSince1970: 2)))
    }

    @Test func aBadCodeDoesNotReplaceAGoodOne() {
        let (inbox, defaults, name) = store()
        defer { defaults.removePersistentDomain(forName: name) }
        inbox.save(code: "K7MWP4XR")
        #expect(!inbox.save(code: "nothing"))
        #expect(inbox.take()?.code == "K7MWP4XR")
    }

    @Test func dropsAStoredValueThatIsNotACode() {
        let (inbox, defaults, name) = store()
        defer { defaults.removePersistentDomain(forName: name) }
        for value: Any in ["K7MWP4XR", ["code": "nothing", "at": 1.0], ["code": "K7MWP4XR"]] {
            defaults.set(value, forKey: ReferralInbox.key)
            #expect(inbox.take() == nil)
            #expect(defaults.object(forKey: ReferralInbox.key) == nil)
        }
    }

    @Test func withoutAnAppGroupItKeepsNothing() {
        let inbox = ReferralInbox(defaults: nil)
        #expect(!inbox.save(code: "K7MWP4XR"))
        #expect(inbox.take() == nil)
    }
}

/// The App Clip inside the built app: the project file embeds it, and its words are complete.
struct ReferralAppClipTests {
    private var clip: Bundle? {
        Bundle(url: Bundle.main.bundleURL.appendingPathComponent("AppClips/CloudfullClip.app"))
    }

    @Test func theAppCarriesTheClipWithTheSameVersion() throws {
        let clip = try #require(clip)
        #expect(clip.bundleIdentifier == "com.cloudfull.app.Clip")
        for key in ["CFBundleShortVersionString", "CFBundleVersion", "MinimumOSVersion"] {
            #expect(clip.object(forInfoDictionaryKey: key) as? String
                    == Bundle.main.object(forInfoDictionaryKey: key) as? String, "\(key)")
        }
        #expect(clip.object(forInfoDictionaryKey: "NSAppClip") != nil)
        #expect(clip.url(forResource: "PrivacyInfo", withExtension: "xcprivacy") != nil)
    }

    @Test(arguments: ["de", "es", "es-419", "fr", "it", "ja", "ko", "pt-BR", "zh-Hans", "zh-Hant"])
    func theClipHasItsThreeLines(language: String) throws {
        let clip = try #require(clip)
        let path = try #require(clip.path(forResource: language, ofType: "lproj"))
        let words = try #require(Bundle(path: path))
        for key in ["Your friend gave\nyou a free month", "Get the app. Your month waits inside.", "Get the app"] {
            let value = words.localizedString(forKey: key, value: "missing", table: nil)
            #expect(value != "missing" && value != key, "\(language): \(key)")
        }
        let title = words.localizedString(forKey: "Your friend gave\nyou a free month", value: nil, table: nil)
        #expect(title.components(separatedBy: "\n").count == 2, "\(language)")
    }
}
