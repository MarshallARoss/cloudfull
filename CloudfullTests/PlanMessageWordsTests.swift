//
//  PlanMessageWordsTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation

/// The words of the plan messages, in every language of the string catalog. The test reads the catalog file.
@Suite("PlanMessageWordsTests")
struct PlanMessageWordsTests {
    static let titles = [
        "Try Cloudfull free for 7 days",
        "Get a free month of Cloudfull",
    ]
    static let others = [
        "Start your free trial and clean your iCloud.",
        "Your first month is on us. Tap to start.",
        "We also tell you about free offers. You can turn this off in Settings.",
        "Free offers",
        "Your first month is free",
        "Then %@ a month. Cancel anytime.",
        "Start my free month",
        "Not now",
    ]
    static let translations = ["de", "es", "es-419", "fr", "it", "ja", "ko", "pt-BR", "zh-Hans", "zh-Hant"]

    private struct Catalog: Decodable {
        struct Entry: Decodable {
            struct Localization: Decodable {
                struct Unit: Decodable { let state: String; let value: String }
                let stringUnit: Unit?
            }
            let localizations: [String: Localization]?
        }
        let strings: [String: Entry]
    }

    private func catalog() throws -> Catalog {
        // The catalog sits in the project: this file is `CloudfullTests/PlanMessageWordsTests.swift`.
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Cloudfull/Localizable.xcstrings")
        return try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url))
    }

    /// The English text is the key itself; then each translation.
    private func texts(_ key: String, in catalog: Catalog) throws -> [(language: String, text: String)] {
        let entry = try #require(catalog.strings[key], "\(key): missing from the catalog")
        var out = [(language: "en", text: key)]
        for language in Self.translations {
            let unit = try #require(entry.localizations?[language]?.stringUnit, "\(key): \(language) has no text")
            #expect(unit.state == "translated", "\(key): \(language)")
            #expect(!unit.value.isEmpty, "\(key): \(language)")
            out.append((language: language, text: unit.value))
        }
        return out
    }

    @Test("Each new string has every language, the same placeholders, and no price")
    func everyLanguage() throws {
        let catalog = try catalog()
        for key in Self.titles + Self.others {
            for (language, text) in try texts(key, in: catalog) {
                #expect(text.components(separatedBy: "%").count == key.components(separatedBy: "%").count, "\(key): \(language)")
                #expect(text.components(separatedBy: "%@").count == key.components(separatedBy: "%@").count, "\(key): \(language)")
                #expect(!text.contains(where: { "$€£¥₩".contains($0) }), "\(key): \(language) has a price")
            }
        }
    }

    @Test("A notification title is at most 40 characters and keeps the app's name")
    func titlesAreShort() throws {
        let catalog = try catalog()
        for key in Self.titles {
            for (language, text) in try texts(key, in: catalog) {
                #expect(text.count <= 40, "\(language): \(text)")
                #expect(text.contains("Cloudfull"), "\(language): \(text)")
            }
        }
    }
}
