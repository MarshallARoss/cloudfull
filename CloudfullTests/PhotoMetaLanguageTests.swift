//
//  PhotoMetaLanguageTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import Testing
@testable import Cloudfull

/// Saved photo details hold display text, so a language change must make them stale.
@Suite struct PhotoMetaLanguageTests {
    private func freshDefaults() -> UserDefaults {
        let name = "PhotoMetaLanguageTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func englishKeepsTheRowsOfTheEnglishOnlyVersion() {
        let since = PhotoMetaLanguage.validSince(localeID: "en|en_US", isEnglish: true, now: Date(), defaults: freshDefaults())
        #expect(since == .distantPast)
    }

    @Test func anotherLanguageDropsTheRowsOfTheEnglishOnlyVersion() {
        let now = Date()
        let since = PhotoMetaLanguage.validSince(localeID: "fr|fr_FR", isEnglish: false, now: now, defaults: freshDefaults())
        #expect(since == now)
    }

    @Test func theDateMovesOnlyWhenTheLanguageChanges() {
        let defaults = freshDefaults()
        let first = Date(timeIntervalSince1970: 1_000)
        let second = Date(timeIntervalSince1970: 2_000)
        let third = Date(timeIntervalSince1970: 3_000)
        #expect(PhotoMetaLanguage.validSince(localeID: "fr|fr_FR", isEnglish: false, now: first, defaults: defaults) == first)
        #expect(PhotoMetaLanguage.validSince(localeID: "fr|fr_FR", isEnglish: false, now: second, defaults: defaults) == first)
        #expect(PhotoMetaLanguage.validSince(localeID: "en|en_US", isEnglish: true, now: third, defaults: defaults) == third)
    }
}
