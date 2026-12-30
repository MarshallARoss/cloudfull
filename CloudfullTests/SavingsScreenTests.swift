//
//  SavingsScreenTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import SwiftUI
import UIKit
import CoreText
import Foundation
@testable import Cloudfull

/// The numbers screen (1.3.12): layout fit on the smallest and the largest phone, large text, the apple outline
/// icon, the words in the string catalog, and the band's wording on the paywall.
@Suite("SavingsScreenTests", .serialized)
@MainActor
struct SavingsScreenTests {

    // MARK: Helpers

    private struct Phone {
        let name: String
        let width: CGFloat
        let height: CGFloat
        let safeTop: CGFloat
        let safeBottom: CGFloat
        let compact: Bool
    }

    private static let phones = [
        Phone(name: "402x874", width: 402, height: 874, safeTop: 62, safeBottom: 34, compact: false),
        Phone(name: "375x667", width: 375, height: 667, safeTop: 20, safeBottom: 0, compact: true),
    ]

    /// An offer built the way the app builds it: the bundled price table, then `SavingsMath.offer`.
    private func offer(gigabytes: Double, storefront: String?) throws -> SavingsOffer {
        let row = ICloudPriceTable.shared.entry(forStorefront: storefront)
        let estimate = LibraryEstimate(photos: 44_801, videos: 3_412, bytes: Int64(gigabytes * 1e9))
        return try SavingsMath.offer(estimate: estimate, prices: row.entry, pricesKey: row.key).get()
    }

    /// The size SwiftUI gives `view` when it is offered `width`. With `framed` false the view is not forced to that
    /// width, so a child that cannot shrink (a fixed-size text) shows up as a result wider than `width`.
    private func measure<V: View>(_ view: V, width: CGFloat, compact: Bool, size: DynamicTypeSize = .large,
                                  framed: Bool = true) -> CGSize {
        let stack = VStack(spacing: 0) { view }
            .environment(\.onboardingCompact, compact)
            .environment(\.dynamicTypeSize, size)
        let host = framed
            ? UIHostingController(rootView: AnyView(stack.frame(width: width)))
            : UIHostingController(rootView: AnyView(stack))
        return host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
    }

    // MARK: Layout fit

    /// The cases of the spec: US 85 GB, US 11,990 GB (a 10 year saving of $3,600), JPY 310 GB, INR 2,450 GB.
    private static let cases: [(gigabytes: Double, storefront: String)] = [
        (87, "USA"), (11_990, "USA"), (310, "JPN"), (2_450, "IND"),
    ]

    @Test("The screen fits above its pinned button at 402 x 874 and 375 x 667, for 1, 5 and 10 years")
    func fitsWithoutScrolling() throws {
        for phone in Self.phones {
            let column = min(OnboardingStyle.maxColumnWidth, phone.width) - 2 * OnboardingStyle.columnInset
            for item in Self.cases {
                let savings = try offer(gigabytes: item.gigabytes, storefront: item.storefront)
                for years in SavingsYearsControl.options {
                    let content = measure(SavingsScreen.content(offer: savings, years: years, onYears: { _ in }),
                                          width: column, compact: phone.compact)
                    let buttons = measure(SavingsScreen.buttons(isBusy: false, onButton: { _ in }),
                                          width: column, compact: phone.compact)
                    // The same sum as `OnboardingLayoutFitTests`: the buttons block with its 16 pt gap, the content's
                    // own 16 pt, and the scaffold's top padding of 24.
                    let usable = phone.height - phone.safeTop - phone.safeBottom - buttons.height - 16
                    let free = usable - 16 - 24 - content.height
                    #expect(content.height > 0 && buttons.height > 0, "\(phone.name): measured nothing")
                    #expect(free >= 0,
                            "\(item.storefront) \(item.gigabytes) GB, \(years) years on \(phone.name) scrolls: content \(content.height) in \(usable); short by \(-free)")
                }
            }
        }
    }

    @Test("Large text: nothing is wider than the column, and the pinned button stays small")
    func largeTextStaysInTheColumn() throws {
        let savings = try offer(gigabytes: 310, storefront: "JPN")
        for phone in Self.phones {
            let column = min(OnboardingStyle.maxColumnWidth, phone.width) - 2 * OnboardingStyle.columnInset
            for size in [DynamicTypeSize.xxxLarge, .accessibility1, .accessibility2, .accessibility5] {
                let content = measure(SavingsScreen.content(offer: savings, years: 10, onYears: { _ in }),
                                      width: column, compact: phone.compact, size: size, framed: false)
                let buttons = measure(SavingsScreen.buttons(isBusy: false, onButton: { _ in }),
                                      width: column, compact: phone.compact, size: size)
                #expect(content.width <= column + 0.5, "\(size) on \(phone.name): content \(content.width) wider than \(column)")
                #expect(content.height > 0)
                // The pinned button never eats the screen (it stops growing at accessibility2).
                #expect(buttons.height < phone.height * 0.2, "\(size) on \(phone.name): button \(buttons.height) tall")
            }
        }
    }

    // MARK: Words

    @Test("Counts are grouped, the plural form is kept")
    func groupedCounts() {
        #expect(SavingsCopy.grouped("From 3412 videos", count: 3412) == "From " + 3_412.formatted() + " videos")
        #expect(SavingsCopy.grouped("And 44801 photos", count: 44_801) == "And " + 44_801.formatted() + " photos")
        #expect(SavingsCopy.grouped("From 12 videos", count: 12) == "From 12 videos")
        #expect(SavingsCopy.grouped("ビデオ9870本", count: 9_870) == "ビデオ" + 9_870.formatted() + "本")
    }

    @Test("Spoken values carry the period the screen does not show")
    func spokenPeriods() {
        #expect(SavingsCopy.spoken("$24", years: 1).contains("$24"))
        #expect(SavingsCopy.spoken("$120", years: 5).contains("5"))
        #expect(SavingsCopy.spoken("$240", years: 10).contains("10"))
        #expect(SavingsCopy.spoken("$24", years: 1) != SavingsCopy.spoken("$24", years: 5))
        #expect(SavingsCopy.spokenSave("$120 in 5 years").contains("$120 in 5 years"))
    }

    // MARK: The apple outline

    @Test("The apple outline stays inside its rect and fills the picture's box (4.2...19.8 by about 3.1...20.5 of 24)")
    func appleOutlineBoundingBox() {
        let rect = CGRect(x: 10, y: 20, width: 48, height: 48)
        let box = AppleOutlineShape().path(in: rect).cgPath.boundingBox
        #expect(rect.contains(box))
        let unit = rect.width / 24
        #expect(abs(box.minX - (rect.minX + 4.2 * unit)) < 0.75)
        #expect(abs(box.maxX - (rect.minX + 19.8 * unit)) < 0.75)
        #expect(abs(box.minY - (rect.minY + 3.1 * unit)) < 0.75)
        #expect(abs(box.maxY - (rect.minY + 20.5 * unit)) < 0.75)
        // A different size scales the same drawing.
        let small = AppleOutlineShape().path(in: CGRect(x: 0, y: 0, width: 24, height: 24)).cgPath.boundingBox
        #expect(abs(small.width - 15.6) < 0.5)
    }

    @Test("The apple outline has three subpaths: body, stem and leaf")
    func appleOutlineParts() {
        var moves = 0
        AppleOutlineShape().path(in: CGRect(x: 0, y: 0, width: 26, height: 26)).forEach { element in
            if case .move = element { moves += 1 }
        }
        #expect(moves == 3)
    }

    // MARK: String catalog

    private static let languages = ["de", "es", "es-419", "fr", "it", "ja", "ko", "pt-BR", "zh-Hans", "zh-Hant"]

    /// The new keys of the numbers screen and the band.
    private static let keys = [
        "Cloudfull can save you", "%@.", "1 year", "5 years", "10 years", "Years", "Your library",
        "From %lld videos", "And %lld photos", "Cheapest iCloud tier", "%@ fits your library",
        "%lld GB", "%lld TB", "Delete with Cloudfull", "You can save", "Start saving",
        "Cloudfull can save you **%@ a year**", "%@ a year", "%@ in %lld years",
        "Cheapest iCloud tier, %@ fits your library, %@", "You can save %@",
    ]

    private func catalog() throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Cloudfull/Localizable.xcstrings")
        let data = try Data(contentsOf: url)
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try #require(root["strings"] as? [String: Any])
    }

    private func specifiers(_ text: String) -> [String] {
        let regex = try? NSRegularExpression(pattern: "%(?:\\d+\\$)?(?:@|lld)")
        let range = NSRange(text.startIndex..., in: text)
        let found = regex?.matches(in: text, range: range).compactMap { Range($0.range, in: text).map { String(text[$0]) } } ?? []
        // `%1$@` and `%@` are the same placeholder: a translation may number them to reorder.
        return found.map { $0.replacingOccurrences(of: "\\d+\\$", with: "", options: .regularExpression) }.sorted()
    }

    /// Every string value of one localization, with its plural form (nil for a plain value).
    private func values(of localization: [String: Any]) -> [(form: String?, value: String)] {
        if let unit = localization["stringUnit"] as? [String: Any], let value = unit["value"] as? String {
            return [(nil, value)]
        }
        let plural = (localization["variations"] as? [String: Any])?["plural"] as? [String: Any] ?? [:]
        return plural.compactMap { form, body in
            guard let unit = (body as? [String: Any])?["stringUnit"] as? [String: Any], let value = unit["value"] as? String else { return nil }
            return (form, value)
        }
    }

    @Test("Every new key has a translator comment and a translated value in all ten languages, with the same placeholders")
    func catalogHasEveryKey() throws {
        let strings = try catalog()
        for key in Self.keys {
            let entry = try #require(strings[key] as? [String: Any], "missing key \(key)")
            #expect((entry["comment"] as? String)?.isEmpty == false, "\(key): no comment")
            let localizations = try #require(entry["localizations"] as? [String: Any])
            let wanted = specifiers(key)
            for language in Self.languages {
                let localization = try #require(localizations[language] as? [String: Any], "\(key): no \(language)")
                let found = values(of: localization)
                #expect(!found.isEmpty, "\(key) \(language): empty")
                for item in found {
                    #expect(!item.value.isEmpty)
                    // A plural form may leave out the number ("one"), never the other placeholders.
                    if item.form == nil || item.form == "other" {
                        #expect(specifiers(item.value) == wanted, "\(key) \(language): placeholders \(specifiers(item.value)) of \(wanted)")
                    }
                    #expect(!item.value.hasPrefix(" ") && !item.value.hasSuffix(" "), "\(key) \(language): stray space")
                }
                if key.hasPrefix("Cloudfull can save you **") {
                    #expect(found.allSatisfy { $0.value.components(separatedBy: "**").count == 3 }, "band \(language): keep both ** markers")
                }
                if key.contains("iCloud") {
                    #expect(found.allSatisfy { $0.value.contains("iCloud") }, "\(key) \(language): iCloud must stay")
                }
                // The headline "Cloudfull can save you" may leave out the app name in de, fr, it and pt-BR on purpose:
                // no natural form with the name, "can" and "you" fits one line of 346 pt there. The name stays on the
                // mascot, the "Delete with Cloudfull" row and the price screen band (the band key keeps it in all languages).
                let headlineWithoutName = key == "Cloudfull can save you" && ["de", "fr", "it", "pt-BR"].contains(language)
                if key.contains("Cloudfull"), !headlineWithoutName {
                    #expect(found.allSatisfy { $0.value.contains("Cloudfull") }, "\(key) \(language): Cloudfull must stay")
                }
            }
        }
    }

    @Test("The plural entries have an English one and other form")
    func pluralEntries() throws {
        let strings = try catalog()
        for key in ["From %lld videos", "And %lld photos"] {
            let entry = try #require(strings[key] as? [String: Any])
            let english = try #require((entry["localizations"] as? [String: Any])?["en"] as? [String: Any])
            #expect(Set(values(of: english).compactMap { $0.form }) == ["one", "other"])
        }
    }

    // MARK: Widths of the words (all ten languages)

    private func bundle(_ language: String) throws -> Bundle {
        let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"), "no \(language).lproj")
        return try #require(Bundle(path: path))
    }

    private func width(_ text: String, size: CGFloat, weight: UIFont.Weight, kern: CGFloat = 0) -> CGFloat {
        let attributed = NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: size, weight: weight), .kern: kern,
        ])
        return ceil(attributed.size().width)
    }

    @Test("Headline line 1 is one line at 30 pt on a 402 pt phone and at 26 pt on a 375 pt phone, in every language")
    func headlineOneLine() throws {
        for language in Self.languages {
            let b = try bundle(language)
            let text = String(localized: "Cloudfull can save you", bundle: b, locale: Locale(identifier: language))
            #expect(text != "Cloudfull can save you", "\(language): not translated")
            #expect(width(text, size: 30, weight: .black, kern: -0.8) <= 346, "\(language): \"\(text)\" too wide at 30 pt")
            #expect(width(text, size: 26, weight: .black, kern: -0.8) <= 319, "\(language): \"\(text)\" too wide at 26 pt")
        }
    }

    @Test("Row words are one line: the tier line and the delete label fit the row at 402 pt")
    func rowWordsOneLine() throws {
        for language in Self.languages {
            let b = try bundle(language)
            let locale = Locale(identifier: language)
            for size in ["200 GB", "2 TB", "12 TB"] {
                let line = String(localized: "\(size) fits your library", bundle: b, locale: locale)
                // The quiet line may use the row's full text width: 346 - 2 x 17 - 34 - 16 = 262.
                #expect(width(line, size: 15, weight: .regular) <= 262, "\(language): \"\(line)\" is too wide")
            }
            let delete = String(localized: "Delete with Cloudfull", bundle: b, locale: locale)
            #expect(width(delete, size: 17, weight: .semibold) <= 262, "\(language): \"\(delete)\" is too wide")
            let segments = ["1 year", "5 years", "10 years"].map { key -> String in
                switch key {
                case "1 year": return String(localized: "1 year", bundle: b, locale: locale)
                case "5 years": return String(localized: "5 years", bundle: b, locale: locale)
                default: return String(localized: "10 years", bundle: b, locale: locale)
                }
            }
            // A segment on a 375 pt phone is (319 - 6 - 4) / 3 wide.
            for segment in segments { #expect(width(segment, size: 15, weight: .semibold) <= 100, "\(language): \"\(segment)\"") }
        }
    }

    /// The lines the text breaks into at `available` points (the system's own line breaker).
    private func lines(_ text: String, available: CGFloat) -> [String] {
        let attributed = NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: 17, weight: .semibold)])
        let typesetter = CTTypesetterCreateWithAttributedString(attributed)
        var start = 0
        var result: [String] = []
        let ns = text as NSString
        while start < ns.length {
            let count = CTTypesetterSuggestLineBreak(typesetter, start, Double(available))
            guard count > 0 else { break }
            result.append(ns.substring(with: NSRange(location: start, length: count)))
            start += count
        }
        return result
    }

    @Test("The paywall band is at most two lines, and the last line is not one or two words, in every language")
    func bandWording() throws {
        // Inside the card: 402 pt phone 402 - 24 - 32 - 22 - 10 = 314; 375 pt phone 287.
        for language in Self.languages + ["en"] {
            let locale = Locale(identifier: language)
            let b = language == "en" ? Bundle.main : try bundle(language)
            for amount in ["$24", "24\u{00A0}€", "R$\u{00A0}132"] {
                let sentence = String(localized: "Cloudfull can save you **\(amount) a year**", bundle: b, locale: locale)
                    .replacingOccurrences(of: "**", with: "")
                for available in [CGFloat(314), 287] {
                    let broken = lines(sentence, available: available)
                    #expect(broken.count <= 2, "\(language) \(available): \(broken)")
                    // Chinese, Japanese and Korean have no spaces to count.
                    if broken.count == 2, !["ja", "ko", "zh-Hans", "zh-Hant"].contains(language) {
                        let words = broken[1].split(whereSeparator: \.isWhitespace).count
                        #expect(words > 2, "\(language) \(available): last line \"\(broken[1])\"")
                    }
                }
            }
        }
    }

    // MARK: The band's rule on the paywall

    @Test("The saving band shows only for the numbers screen's paywall: a set amount, an onboarding source, no dead end")
    func bandRule() {
        #expect(PaywallView.savingBandText(band: "$24", source: .onboardingEnd, hasDeadEnd: false) == "$24")
        #expect(PaywallView.savingBandText(band: "$24", source: .hardReplay, hasDeadEnd: false) == "$24")
        #expect(PaywallView.savingBandText(band: nil, source: .onboardingEnd, hasDeadEnd: false) == nil)
        #expect(PaywallView.savingBandText(band: "", source: .onboardingEnd, hasDeadEnd: false) == nil)
        #expect(PaywallView.savingBandText(band: "$24", source: .onboardingEnd, hasDeadEnd: true) == nil)
        for source in [Entitlements.PaywallSource.keep, .unkeep, .delete, .share, .album, .shrink, .emptyBin, .settings, .onboarding, .hardGate,
                       .eachOpen, .planTrial, .planMonth] {
            #expect(PaywallView.savingBandText(band: "$24", source: source, hasDeadEnd: false) == nil, "\(source)")
        }
    }
}
