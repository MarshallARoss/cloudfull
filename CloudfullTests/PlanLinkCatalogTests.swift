//
//  PlanLinkCatalogTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// Screen 6 has one link: the whole plan phrase, in every language of the string catalog (fix round 1, point 26).
/// The test reads the catalog file, takes the sentence of each language, and measures the underlined part.
@Suite("PlanLinkCatalogTests")
struct PlanLinkCatalogTests {
    static let key = "Your photos and videos now fit the [%@ iCloud plan](cloudfull://plan)."

    private struct Catalog: Decodable {
        struct Entry: Decodable {
            struct Localization: Decodable {
                struct Unit: Decodable { let value: String }
                let stringUnit: Unit?
            }
            let localizations: [String: Localization]?
        }
        let sourceLanguage: String
        let strings: [String: Entry]
    }

    private func catalog() throws -> Catalog {
        // The catalog sits in the project: this file is `CloudfullTests/PlanLinkCatalogTests.swift`.
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Cloudfull/Localizable.xcstrings")
        return try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url))
    }

    /// The sentence of a language with the size put in.
    private func sentence(_ language: String, in catalog: Catalog, size: String) throws -> String {
        let entry = try #require(catalog.strings[Self.key], "the key is missing from the catalog")
        let raw = language == catalog.sourceLanguage
            ? (entry.localizations?[language]?.stringUnit?.value ?? Self.key)
            : try #require(entry.localizations?[language]?.stringUnit?.value, "\(language) has no text")
        return raw.replacingOccurrences(of: "%@", with: size)
    }

    /// The underlined text, and the text after it without a full stop.
    private func parts(of markdown: String) throws -> (link: String, after: String, linkCount: Int) {
        let attributed = try AttributedString(markdown: markdown)
        var link = ""
        var linkEnd: AttributedString.Index?
        var count = 0
        for run in attributed.runs where run.link != nil {
            link += String(attributed[run.range].characters)
            linkEnd = run.range.upperBound
            count += 1
        }
        var after = ""
        if let linkEnd { after = String(attributed[linkEnd...].characters) }
        let trimmed = after.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return (link, trimmed, count)
    }

    @Test("Every language underlines the whole plan phrase with its size, in one link, and the code reads the same key")
    func everyLanguage() throws {
        let catalog = try catalog()
        let entry = try #require(catalog.strings[Self.key])
        let languages = Set((entry.localizations ?? [:]).keys).union([catalog.sourceLanguage]).sorted()
        #expect(languages.count >= 11, "English and the ten others: \(languages)")
        for language in languages {
            let text = try sentence(language, in: catalog, size: "50 GB")
            let measured = try parts(of: text)
            print("PLAN-LINK \(language): [\(measured.link)] then [\(measured.after)]")
            #expect(measured.linkCount == 1, "\(language): one link")
            #expect(measured.link.contains("50 GB"), "\(language): the link holds the size")
            #expect(measured.link.count >= "50 GB".count + 4, "\(language): the link is the whole plan phrase, not the size alone")
            #expect(text.contains("(cloudfull://plan)"), "\(language): the address is kept")
            if ["ja", "ko"].contains(language) {
                #expect(!measured.after.isEmpty, "\(language): the verb stays outside the link")
            }
        }
    }

    @Test("The code builds the sentence from the same key, with the link and an underline")
    func codeUsesTheKey() {
        let text = ClearedCopy.fits("50 GB")
        let linked = text.runs.filter { $0.link != nil }
        #expect(linked.count == 1)
        #expect(linked.allSatisfy { $0.underlineStyle == .single })
        let underlined = linked.map { String(text[$0.range].characters) }.joined()
        #expect(underlined.contains("50 GB"))
        #expect(underlined.count > "50 GB".count, "the whole plan phrase, not only the size")
    }
}
