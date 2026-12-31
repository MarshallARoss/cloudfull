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

/// The numbers screen: layout fit on the smallest and the largest phone, large text, the two cards' amounts, the words
/// in the string catalog, and the band's wording on the paywall.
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
        Phone(name: "440x956", width: 440, height: 956, safeTop: 62, safeBottom: 34, compact: false),
    ]

    /// An offer built the way the app builds it: the bundled price table, then `SavingsMath.offer`.
    private func offer(gigabytes: Double, storefront: String?) throws -> SavingsOffer {
        let row = ICloudPriceTable.shared.entry(forStorefront: storefront)
        let estimate = LibraryEstimate(photos: 44_801, videos: 3_412, bytes: Int64(gigabytes * Double(ICloudTier.bytesPerGB)))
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

    /// The cases of the spec: US 85 GB, US 11,990 GB (a 10 year saving of $3600), JPY 310 GB, INR 2,450 GB.
    private static let cases: [(gigabytes: Double, storefront: String)] = [
        (87, "USA"), (11_990, "USA"), (310, "JPN"), (2_450, "IND"), (11_990, "IDN"), (11_990, "KOR"), (11_990, "COL"),
    ]

    @Test("The screen fits above its pinned button at 402 x 874, 375 x 667 and 440 x 956, for 1, 5 and 10 years")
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
                    // own 16 pt, and this screen's top padding.
                    let usable = phone.height - phone.safeTop - phone.safeBottom - buttons.height - 16
                    let free = usable - 16 - SavingsScreen.topPadding(compact: phone.compact) - content.height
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

    // MARK: The amounts

    @Test("Before minus after is the saving of the headline, for 1, 5 and 10 years, in several currencies")
    func beforeMinusAfterIsTheSaving() throws {
        for storefront in ["USA", "DEU", "JPN", "IND", "IDN", "KOR", "COL", "BRA", "GBR", "CHE"] {
            for gigabytes in [87.0, 310, 2_450, 11_990] {
                let savings = try offer(gigabytes: gigabytes, storefront: storefront)
                for years in SavingsYearsControl.options {
                    let before = savings.cost(years: years)
                    let after = savings.costAfter(years: years)
                    #expect(before - after == savings.saving(years: years), "\(storefront) \(gigabytes) GB, \(years) years")
                    #expect(after >= 0 && after < before)
                    // The same in the shown text: rounding to the shown decimals changes nothing.
                    let locale = Locale(identifier: "en_US")
                    let format = Decimal.FormatStyle.Currency(code: savings.currency, locale: locale)
                    let shown = try [before, after, savings.saving(years: years)].map {
                        try Decimal(savings.money($0, locale: locale), format: format)
                    }
                    #expect(shown[0] - shown[1] == shown[2], "\(storefront) \(gigabytes) GB, \(years) years: \(shown)")
                }
            }
        }
    }

    @Test("The headline amount has no full stop, and no catalog key puts one there")
    func headlineAmountHasNoStop() throws {
        for storefront in ["USA", "DEU", "JPN", "IND"] {
            let savings = try offer(gigabytes: 310, storefront: storefront)
            for language in Self.languages + ["en"] {
                let text = savings.money(savings.saving(years: 5), locale: Locale(identifier: language))
                #expect(!text.hasSuffix(".") && !text.hasSuffix("。"), "\(storefront) \(language): \(text)")
            }
        }
        #expect(try catalog()["%@."] == nil)
    }

    @Test("The period under each price follows the year switch")
    func periodFollowsTheSwitch() {
        #expect(SavingsCopy.period(1) == "over 1 year")
        #expect(SavingsCopy.period(5) == "over 5 years")
        #expect(SavingsCopy.period(10) == "over 10 years")
        for years in SavingsYearsControl.options {
            let spoken = SavingsCopy.spokenCard(title: SavingsCopy.beforeTitle, amount: "$180", years: years, size: "200 GB")
            #expect(spoken == "Before Cloudfull, $180 to Apple \(SavingsCopy.period(years)), 200 GB iCloud plan")
        }
    }

    @Test("A wrapped sentence never ends with one word, and a size never breaks")
    func sentences() {
        #expect(SavingsCopy.deleteSentence("155 GB") == "Delete 155\u{00A0}GB with\u{00A0}Cloudfull.")
        #expect(SavingsCopy.planSentence(from: "200 GB", to: "50 GB")
            == "Go from the 200\u{00A0}GB plan to 50\u{00A0}GB.".replacingOccurrences(of: "to 50", with: "to\u{00A0}50"))
        #expect(SavingsCopy.tied("Word") == "Word")
    }

    @Test("Spoken values carry the period the screen does not show")
    func spokenPeriods() {
        #expect(SavingsCopy.spoken("$24", years: 1).contains("$24"))
        #expect(SavingsCopy.spoken("$120", years: 5).contains("5"))
        #expect(SavingsCopy.spoken("$240", years: 10).contains("10"))
        #expect(SavingsCopy.spoken("$24", years: 1) != SavingsCopy.spoken("$24", years: 5))
        #expect(SavingsCopy.spokenSave("$120 in 5 years").contains("$120 in 5 years"))
    }

    // MARK: String catalog

    private static let languages = ["de", "es", "es-419", "fr", "it", "ja", "ko", "pt-BR", "zh-Hans", "zh-Hant"]

    /// The keys of the numbers screen and the band.
    private static let keys = [
        "Cloudfull can save you", "1 year", "5 years", "10 years", "Years", "Start saving",
        "Before\nCloudfull", "After\nCloudfull", "to Apple", "over 1 year", "over 5 years", "over 10 years", "iCloud plan",
        "%@, %@ to Apple %@, %@ iCloud plan", "Delete %@ with Cloudfull.", "Go from the %@ plan to %@.",
        "Cloudfull can save you (band)", "%lld GB", "%lld TB",
        "Cloudfull can save you **%@**", "%@ a year", "%@ in %lld years", "You can save %@",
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
                    if key.contains("\n") { #expect(item.value.components(separatedBy: "\n").count == 2, "\(key) \(language): two lines") }
                    if language == "fr" {
                        #expect(!item.value.contains(" :") && !item.value.contains(" !"), "\(key): French needs a no-break space")
                    }
                }
                if key.hasPrefix("Cloudfull can save you **") {
                    #expect(found.allSatisfy { $0.value.components(separatedBy: "**").count == 3 }, "band \(language): keep both ** markers")
                }
                if key.contains("iCloud") {
                    #expect(found.allSatisfy { $0.value.contains("iCloud") }, "\(key) \(language): iCloud must stay")
                }
                // The headline "Cloudfull can save you" may leave out the app name in de, fr, it and pt-BR on purpose:
                // no natural form with the name, "can" and "you" fits one line of 346 pt there. The name stays on the
                // mascot, the two cards and the sentence under them (the price screen band keeps it in all languages). The
                // navy band of this screen follows the headline.
                let headlineWithoutName = ["Cloudfull can save you", "Cloudfull can save you (band)"].contains(key)
                    && ["de", "fr", "it", "pt-BR"].contains(language)
                // The band also leaves it out in Japanese and Korean: with it the words and the amount need two lines.
                let bandWithoutName = key == "Cloudfull can save you (band)" && ["ja", "ko"].contains(language)
                if key.contains("Cloudfull"), !headlineWithoutName, !bandWithoutName {
                    #expect(found.allSatisfy { $0.value.contains("Cloudfull") }, "\(key) \(language): Cloudfull must stay")
                }
            }
        }
    }

    /// A translation that swaps two values must number them ("%2$lld ... %1$@"). Without the numbers the app reads a
    /// number as an object and stops: the numbers screen did so in Japanese, Korean and Chinese.
    @Test("No translation in the whole catalog reads its values in another order than the key without numbering them")
    func argumentOrder() throws {
        let regex = try NSRegularExpression(pattern: "%(\\d+\\$)?(@|lld)")
        func found(_ text: String) -> [(position: Int?, type: String)] {
            let ns = text as NSString
            return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { match in
                let number = match.range(at: 1).location == NSNotFound ? nil : Int(ns.substring(with: match.range(at: 1)).dropLast())
                return (number, ns.substring(with: match.range(at: 2)))
            }
        }
        for (key, raw) in try catalog() {
            let wanted = found(key).map(\.type)
            guard Set(wanted).count > 1, let entry = raw as? [String: Any],
                  let localizations = entry["localizations"] as? [String: Any] else { continue }
            for (language, localization) in localizations {
                for item in values(of: localization as? [String: Any] ?? [:]) {
                    for (index, one) in found(item.value).enumerated() {
                        let place = (one.position ?? index + 1) - 1
                        #expect(wanted.indices.contains(place) && wanted[place] == one.type,
                                "\(key) \(language): \"\(item.value)\"")
                    }
                }
            }
        }
    }

    @Test("The spoken amount over several years is built in every language")
    func spokenPeriodInEveryLanguage() throws {
        for language in Self.languages {
            let b = try bundle(language)
            let text = String(localized: "\("$120") in \(5) years", bundle: b, locale: Locale(identifier: language))
            #expect(text.contains("$120") && text.contains("5"), "\(language): \(text)")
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

    @Test("Card words fit a card, and the two sentences are one line each, at 402 pt in every language")
    func cardWordsFit() throws {
        for language in Self.languages {
            let b = try bundle(language)
            let locale = Locale(identifier: language)
            // A card is (346 - 10) / 2 = 168 pt wide, with 8 pt padding on each side.
            for title in [String(localized: "Before\nCloudfull", bundle: b, locale: locale),
                          String(localized: "After\nCloudfull", bundle: b, locale: locale)] {
                for part in title.components(separatedBy: "\n") {
                    #expect(width(part, size: 16, weight: .heavy) <= 152, "\(language): \"\(part)\"")
                }
            }
            // These two lines keep 8 pt more on each side, clear of the arrow.
            for line in [String(localized: "to Apple", bundle: b, locale: locale),
                         String(localized: "over 1 year", bundle: b, locale: locale),
                         String(localized: "over 10 years", bundle: b, locale: locale)] {
                #expect(width(line, size: 15, weight: .bold) <= 136, "\(language): \"\(line)\"")
            }
            #expect(width(String(localized: "iCloud plan", bundle: b, locale: locale), size: 15, weight: .regular) <= 152, "\(language)")
            // The sentences have 346 - 16 = 330 pt. A longer one may wrap once.
            let delete = String(localized: "Delete \("155 GB") with Cloudfull.", bundle: b, locale: locale)
            let plan = String(localized: "Go from the \("200 GB") plan to \("50 GB").", bundle: b, locale: locale)
            for sentence in [delete, plan] {
                #expect(width(sentence, size: 17, weight: .semibold) <= 2 * 330, "\(language): \"\(sentence)\"")
            }
            let segments = [String(localized: "1 year", bundle: b, locale: locale),
                            String(localized: "5 years", bundle: b, locale: locale),
                            String(localized: "10 years", bundle: b, locale: locale)]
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
            for amount in ["$24", "$120", "$240", "24\u{00A0}€", "R$\u{00A0}132"] {
                let sentence = String(localized: "Cloudfull can save you **\(amount)**", bundle: b, locale: locale)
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
        for source in [Entitlements.PaywallSource.keep, .unkeep, .delete, .share, .album, .shrink, .emptyBin, .settings, .onboarding, .hardGate] {
            #expect(PaywallView.savingBandText(band: "$24", source: source, hasDeadEnd: false) == nil, "\(source)")
        }
    }
}
