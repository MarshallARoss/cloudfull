//
//  SavingsPathScreenTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import SwiftUI
import UIKit
@testable import Cloudfull

/// The savings screens in every language: nothing wider than the column, every amount whole on one line, the layout
/// rule of the column, the words through the real calls, and the catalog. No StoreKit.
@Suite("SavingsPathScreenTests", .serialized)
@MainActor
struct SavingsPathScreenTests {

    private static let screens: [OnboardingScreen] = [.savingsPay, .savingsGoal, .savingsAmount, .savingsChat, .savingsPile]
    private static let phones = [SavingsShots.se, SavingsShots.mini, SavingsShots.designed, SavingsShots.largest]
    private static let sizes: [DynamicTypeSize] = [.large, .xxxLarge, .accessibility5]
    private static let longStorefronts = ["IDN", "VNM", "TZA", "COL", "KOR", "CHL"]
    /// Nothing is drawn this close to a side: the column starts at 28 and a bubble's tail at 19.
    private static let margin = 16

    // MARK: Nothing wider than the screen

    /// The screen on a plain background, with no sky, as pixels at scale 1.
    private func pixels(_ screen: OnboardingScreen, offer: SavingsOffer, words: SavingsCopy, phone: SavingsShots.Phone,
                        textSize: DynamicTypeSize, motion: Bool = false,
                        settle: Duration = .milliseconds(60)) async -> (data: [UInt8], width: Int, height: Int)? {
        let root = SavingsPathScreen(screen: screen, offer: offer, isBusy: false, words: words, onButton: { _ in })
            .environment(\.savingsMotion, motion)
            .background(OnboardingStyle.sky)
            .safeAreaPadding(.top, phone.safeTop)
            .safeAreaPadding(.bottom, phone.safeBottom)
            .ignoresSafeArea()
            .environment(\.dynamicTypeSize, textSize)
        let host = UIHostingController(rootView: root)
        host.safeAreaRegions = []
        host.traitOverrides.userInterfaceStyle = .light
        let frame = CGRect(x: 0, y: 0, width: phone.width, height: phone.height)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: frame)
        window.frame = frame
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()
        try? await Task.sleep(for: settle)
        window.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(bounds: frame, format: format).image { _ in
            window.drawHierarchy(in: frame, afterScreenUpdates: true)
        }
        guard let cg = image.cgImage else { return nil }
        var data = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
        let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: cg.width, height: cg.height,
                                          bitsPerComponent: 8, bytesPerRow: cg.width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            return true
        }
        return drawn ? (data, cg.width, cg.height) : nil
    }

    /// The first pixel in a side margin, above the button, that is not the background.
    private func markInMargin(_ image: (data: [UInt8], width: Int, height: Int), top: Int, bottom: Int) -> (x: Int, y: Int)? {
        func color(_ x: Int, _ y: Int) -> [Int] {
            let i = (y * image.width + x) * 4
            return [Int(image.data[i]), Int(image.data[i + 1]), Int(image.data[i + 2])]
        }
        let background = color(2, top)
        for y in top..<min(bottom, image.height) {
            for x in Array(0..<Self.margin) + Array((image.width - Self.margin)..<image.width)
            where zip(color(x, y), background).contains(where: { abs($0 - $1) > 12 }) {
                return (x, y)
            }
        }
        return nil
    }

    private func check(_ language: String, storefront: String, gigabytes: Double, phones: [SavingsShots.Phone],
                       sizes: [DynamicTypeSize]) async throws {
        let offer = try #require(SavingsShots.offer(gigabytes, storefront: storefront))
        let words = SavingsShots.words(language)
        for screen in Self.screens {
            for phone in phones {
                for size in sizes {
                    let image = try #require(await pixels(screen, offer: offer, words: words, phone: phone, textSize: size))
                    // The button area (the button, 16 under it) is not part of the check: it has the column's inset.
                    let found = markInMargin(image, top: Int(phone.safeTop), bottom: Int(phone.height - phone.safeBottom) - 90)
                    #expect(found == nil,
                            "\(language) \(storefront) \(screen.rawValue) \(phone.label) \(size): drawn at \(String(describing: found))")
                }
            }
        }
    }

    @Test("Nothing is wider than the column: every language, the narrow and the large phones, three text sizes")
    func insideTheColumn() async throws {
        for language in SavingsShots.languages {
            try await check(language, storefront: SavingsShots.storefronts[language] ?? "USA", gigabytes: 9_000,
                            phones: [SavingsShots.mini, SavingsShots.designed], sizes: Self.sizes)
        }
    }

    @Test("Nothing is wider than the column with the longest amounts, and on the short and the largest phone")
    func longAmountsInsideTheColumn() async throws {
        for storefront in Self.longStorefronts {
            try await check("en", storefront: storefront, gigabytes: 9_000, phones: [SavingsShots.mini],
                            sizes: [.large, .accessibility5])
        }
        for language in ["en", "de", "ja"] {
            try await check(language, storefront: SavingsShots.storefronts[language] ?? "USA", gigabytes: 1_000,
                            phones: [SavingsShots.se, SavingsShots.largest], sizes: [.large])
        }
    }

    // MARK: The big amount

    /// The first and last row that hold each color, and the rows between that are too close: navy words within `clear`
    /// points of the red amount.
    private func amountRows(language: String, storefront: String, gigabytes: Double, width: CGFloat,
                            textSize: DynamicTypeSize, clear: Int = 6) async throws -> (red: ClosedRange<Int>, navy: [Int]) {
        let offer = try #require(SavingsShots.offer(gigabytes, storefront: storefront))
        let words = SavingsShots.words(language)
        let frame = CGRect(x: 0, y: 0, width: width, height: 2_000)
        let root = VStack(spacing: 0) {
            SavingsAmountScreen(offer: offer, words: words, area: CGSize(width: width, height: 700),
                                amountColor: Color(.sRGB, red: 1, green: 0, blue: 0))
            Spacer(minLength: 0)
        }
        .background(OnboardingStyle.sky)
        .ignoresSafeArea()
        .environment(\.dynamicTypeSize, textSize)
        let host = UIHostingController(rootView: root)
        host.safeAreaRegions = []
        let window = UIWindow(frame: frame)
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.frame = frame
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()
        try? await Task.sleep(for: .milliseconds(80))
        window.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(bounds: frame, format: format).image { _ in
            window.drawHierarchy(in: frame, afterScreenUpdates: true)
        }
        let cg = try #require(image.cgImage)
        var data = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
        data.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: cg.width, height: cg.height, bitsPerComponent: 8,
                      bytesPerRow: cg.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        }
        var red: [Int] = [], navy: [Int] = []
        for y in 0..<cg.height {
            var isRed = false, isNavy = false
            for x in 0..<cg.width {
                let i = (y * cg.width + x) * 4
                let (r, g, b) = (data[i], data[i + 1], data[i + 2])
                if r > 180 && g < 90 && b < 90 { isRed = true }
                if r < 80 && g < 80 && b < 100 { isNavy = true }
            }
            if isRed { red.append(y) }
            if isNavy { navy.append(y) }
        }
        return (try #require(red.first)...(try #require(red.last)), navy)
    }

    @Test("The big amount keeps clear of the lines above and below it, also when it shrinks",
          arguments: ["USA", "IDN", "VNM", "TZA", "COL", "KOR", "JPN"])
    func amountKeepsClear(storefront: String) async throws {
        let language = ["KOR": "ko", "JPN": "ja"][storefront] ?? "en"
        for gigabytes in [1_000.0, 4_000, 9_000] {
            for width in [375.0, 402] {
                for size in [DynamicTypeSize.large, .accessibility5] {
                    let rows = try await amountRows(language: language, storefront: storefront, gigabytes: gigabytes,
                                                    width: width, textSize: size)
                    let near = (rows.red.lowerBound - 6)...(rows.red.upperBound + 6)
                    let label = "\(storefront) \(Int(gigabytes)) \(Int(width)) \(size): digits in rows \(rows.red)"
                    #expect(!rows.navy.contains { near.contains($0) },
                            "\(label), words in \(rows.navy.filter { near.contains($0) })")
                    #expect(rows.navy.contains { $0 < rows.red.lowerBound }, "\(label), a line above")
                    #expect(rows.navy.contains { $0 > rows.red.upperBound }, "\(label), a line below")
                }
            }
        }
    }

    // MARK: Large text

    private func scrollView(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView { return scroll }
        return view.subviews.lazy.compactMap { self.scrollView(in: $0) }.first
    }

    @Test("At the largest text the chat moves down to our price, with and without motion", arguments: [false, true])
    func chatShowsThePrice(motion: Bool) async throws {
        let offer = try #require(SavingsShots.offer(1_000, storefront: "USA"))
        let phone = SavingsShots.mini
        let root = SavingsPathScreen(screen: .savingsChat, offer: offer, isBusy: false, words: SavingsShots.words("en"),
                                     onButton: { _ in })
            .environment(\.savingsMotion, motion)
            .environment(\.dynamicTypeSize, .accessibility5)
        let host = UIHostingController(rootView: root)
        let frame = CGRect(x: 0, y: 0, width: phone.width, height: phone.height)
        let window = UIWindow(frame: frame)
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.frame = frame
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        window.layoutIfNeeded()
        try? await Task.sleep(for: .milliseconds(motion ? 2_800 : 500))
        let scroll = try #require(scrollView(in: host.view))
        #expect(scroll.contentSize.height > scroll.bounds.height, "the chat does not fit at this size")
        #expect(scroll.contentOffset.y + scroll.adjustedContentInset.top > 40, "it moved: \(scroll.contentOffset.y)")
    }

    @Test("Large Japanese and Chinese text breaks between phrases only")
    func japaneseAndChinesePhrases() {
        #expect(SavingsText.phrases("料金はいくら？") == ["料金は", "いくら？"])
        #expect(SavingsText.phrases("一回だけ") == ["一回だけ"])
        #expect(SavingsText.phrases("毎日使えば") == ["毎日", "使えば"])
        for text in ["月¥1500のプランから", "払うことになりそうです。", "就能从每月¥68.00的套餐", "就能從每月的方案"] {
            let parts = SavingsText.phrases(text)
            #expect(parts.joined() == text)
            #expect(parts.count > 1, "\(parts)")
            #expect(!parts.contains { $0.hasPrefix("の") || $0.hasPrefix("的") || $0.hasPrefix("から") }, "\(parts)")
        }
        let english = "can get you from the $9.99/month iCloud plan"
        #expect(SavingsText.joiningPhrases(english) == english)
    }

    @Test("Large text is capped so the longest word or phrase fits the width")
    func largeTextFitsItsLongestPart() {
        for (text, width) in [("払っていますか？", 280.0), ("iCloud代として", 150),
                              ("kommst du vom Tarif für 59,99\u{00A0}€/Monat", 280)] {
            // The smallest step of the fitted text: the one that wraps.
            let size = SavingsText.fitting(text, size: 60, width: width) * SavingsMetrics.accessibilityFloor
            #expect(size < 60 * SavingsMetrics.accessibilityFloor, "\(text)")
            let font = UIFont.systemFont(ofSize: size, weight: .black)
            for part in SavingsText.phrases(text) {
                #expect((part as NSString).size(withAttributes: [.font: font]).width <= width, "\(part) at \(size)")
            }
        }
        #expect(SavingsText.fitting("How much is it?", size: 40, width: 300) == 40)
    }

    @Test("The second plan's words stay right of the falling line")
    func wordsClearOfTheLine() {
        for height in [170.0, 260, 358] {
            let size = CGSize(width: 346, height: height)
            let textBottom = SavingsGoalCard.toPlanFromBottom
            let width = SavingsGraph.widthRightOfCurve(in: size, textBottom: textBottom)
            let left = size.width - SavingsGraph.textTrailing - width
            let lineAtTextBottom = SavingsGraph.curve(in: size).filter { $0.y <= height - textBottom }.map(\.x).max() ?? 0
            #expect(left >= lineAtTextBottom + 9, "\(height): words from \(left), line at \(lineAtTextBottom)")
            #expect(width > 120, "\(height): \(width)")
        }
    }

    // MARK: Motion

    @Test("The motion of a screen ends in the same picture as the screen with no motion",
          arguments: [OnboardingScreen.savingsGoal, .savingsChat, .savingsPile])
    func motionEndsInPlace(screen: OnboardingScreen) async throws {
        let offer = try #require(SavingsShots.offer(1_000, storefront: "USA"))
        let words = SavingsShots.words("en")
        let still = try #require(await pixels(screen, offer: offer, words: words, phone: SavingsShots.designed,
                                              textSize: .large, settle: .milliseconds(300)))
        // The longest motion (the chat) ends before 2 seconds.
        let moved = try #require(await pixels(screen, offer: offer, words: words, phone: SavingsShots.designed,
                                              textSize: .large, motion: true, settle: .milliseconds(2_800)))
        let differing = stride(from: 0, to: still.data.count, by: 4).filter { i in
            (0..<3).contains { abs(Int(still.data[i + $0]) - Int(moved.data[i + $0])) > 24 }
        }.count
        #expect(differing < still.width * still.height / 500, "\(screen.rawValue): \(differing) pixels differ")
    }

    // MARK: Amounts are whole

    private func width(_ text: String, size: CGFloat, weight: UIFont.Weight, tracking: CGFloat) -> CGFloat {
        NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: size, weight: weight),
                                                      .kern: size * tracking]).size().width
    }

    @Test("Every amount of every storefront fits its place at the smallest size it may take, so none is cut")
    func amountsFit() {
        // The narrowest phone: 375 wide, so 319 between the two insets.
        let column: CGFloat = 375 - 2 * OnboardingStyle.columnInset
        var checked = 0
        for storefront in ICloudPriceTable.shared.storefronts.keys.sorted() {
            for library in SavingsShots.libraries {
                guard let offer = SavingsShots.offer(library.gigabytes, storefront: storefront) else { continue }
                checked += 1
                let month = offer.month(offer.appleMonth)
                // The smallest size each amount may take, and the room it has there.
                let places: [(String, String, CGFloat, CGFloat)] = [
                    ("headline box", offer.yearText, SavingsPayScreen.textSize * SavingsMetrics.headlineFloor, column - 20),
                    ("big saving", offer.savingText,
                     SavingsAmountScreen.amountSize(offer.savingText) * SavingsMetrics.amountFloor, column),
                    ("chat price", offer.ourPrice,
                     SavingsChatScreen.priceSize(offer.ourPrice) * SavingsMetrics.chatPriceFloor, column - 52),
                    ("bill", month, SavingsPileScreen.billTextSize(month) * SavingsMetrics.pileFloor,
                     SavingsPileScreen.billSize.width - 8),
                    ("year box", offer.yearText, 33 * SavingsMetrics.pileFloor, SavingsPileScreen.yearBox.width - 16),
                    ("price box", offer.ourPrice, 33 * SavingsMetrics.pileFloor, SavingsPileScreen.priceBox.width - 16),
                ]
                for (place, amount, size, room) in places {
                    let needed = width(amount, size: size, weight: .black, tracking: -0.03)
                    #expect(needed <= room, "\(storefront) \(library.name) \(place): \(amount) needs \(needed) of \(room)")
                }
            }
        }
        #expect(checked > 400, "the table was walked: \(checked)")
    }

    // MARK: The column

    @Test("A short screen takes from the gaps first, then from the pictures; a tall one gives to the gaps that stretch")
    func columnRule() {
        let items: [(slot: SavingsSlot, ideal: CGFloat)] = [
            (.gap(ideal: 40, min: 12, stretch: 0), 0), (.content, 100),
            (.gap(ideal: 60, min: 20, stretch: 1), 0), (.picture(minScale: 0.5), 100),
        ]
        #expect(SavingsColumn.heights(items, in: 300) == [40, 100, 60, 100])
        #expect(SavingsColumn.heights(items, in: 360) == [40, 100, 120, 100])
        // 34 short: half of what the two gaps can give (28 + 40).
        #expect(SavingsColumn.heights(items, in: 266) == [26, 100, 40, 100])
        // 93 short: the gaps give all 68, the picture gives 25 of its 50.
        #expect(SavingsColumn.heights(items, in: 207) == [12, 100, 20, 75])
        // Too short for all of it: the smallest form, and the page scrolls.
        #expect(SavingsColumn.heights(items, in: 100) == [12, 100, 20, 50])
    }

    // MARK: The words

    @Test("Each sentence with two amounts goes through the real call in every language with both amounts")
    func twoValueSentences() {
        let english = SavingsShots.words("en")
        for language in SavingsShots.languages {
            let words = SavingsShots.words(language)
            let goal = words.goalSpoken(from: "A111", to: "B222")
            let apple = words.appleSpoken(month: "A111", year: "B222")
            for text in [goal, apple] {
                #expect(text.components(separatedBy: "A111").count == 2, "\(language): \(text)")
                #expect(text.components(separatedBy: "B222").count == 2, "\(language): \(text)")
                #expect(!text.contains("%"), "\(language): \(text)")
            }
            if language != "en" {
                #expect(goal != english.goalSpoken(from: "A111", to: "B222"), "\(language) is not translated")
                #expect(apple != english.appleSpoken(month: "A111", year: "B222"), "\(language) is not translated")
            }
        }
    }

    private func oneValueSentences(_ words: SavingsCopy) -> [String] {
        [words.payHeadline("A111"), words.fromPlan("A111"), words.toPlan("A111"), words.savingEveryYear("A111"),
         words.everyMonth("A111"), words.savingSpoken("A111"), words.canSaveSpoken("A111"),
         words.oneTimeSpoken("A111"), words.weChargeSpoken("A111")]
    }

    private func plainSentences(_ words: SavingsCopy) -> [String] {
        [words.showSavings, words.everyDay, words.thatsSaving, words.everyYear, words.whatCost, words.whatICloudCosts, words.canSave,
         words.whatCharge, words.oneTime, words.appleCharges, words.weCharge, words.letsDoIt]
    }

    @Test("Each sentence with one amount holds it once, and no language shows the English words")
    func oneValueAndPlain() {
        let english = SavingsShots.words("en")
        for language in SavingsShots.languages {
            let words = SavingsShots.words(language)
            for text in oneValueSentences(words) {
                #expect(text.components(separatedBy: "A111").count == 2, "\(language): \(text)")
                #expect(!text.contains("%") && !text.contains("+") && !text.contains("GB"), "\(language): \(text)")
            }
            guard language != "en" else { continue }
            for (text, original) in zip(plainSentences(words) + oneValueSentences(words),
                                        plainSentences(english) + oneValueSentences(english)) {
                #expect(text != original, "\(language) shows English: \(text)")
            }
        }
    }

    @Test("Large text flows as one sentence: spaces between words, nothing between two Japanese characters")
    func flow() {
        #expect(SavingsText.flow("It looks like\nyou pay") == "It looks like you pay")
        #expect(SavingsText.flow("今年は\n払う") == "今年は払う")
        #expect(SavingsText.flow("올해 iCloud\n요금") == "올해 iCloud 요금")
        #expect(SavingsText.flow("one line") == "one line")
    }

    // MARK: The catalog and the source

    private struct Catalog: Decodable {
        struct Unit: Decodable { let value: String }
        struct Localization: Decodable { let stringUnit: Unit? }
        struct Entry: Decodable {
            let comment: String?
            let localizations: [String: Localization]?
        }
        let strings: [String: Entry]
    }

    private static let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    /// Every key of the path and of the price screen's new words.
    private static let keys = [
        "It looks like\nyou’re going\nto pay Apple\n%@ for iCloud\nthis year.", "Yikes", "Using Cloudfull\nevery day",
        "can get you from the\n%@/month iCloud plan", "down to the\n%@/month iCloud plan", "Today", "Goal", "Show me the savings",
        "That’s a savings of", "every year", "What does it cost?", "What does iCloud cost?", "Cloudfull can save you", "%@ every year",
        "What does Apple\ncharge you?", "%@ every month", "one time", "Apple charges\nyou 12 times\na year.",
        "We charge you\nonly one time.", "Let’s do it",
        "Using Cloudfull every day can get you from the %@ a month iCloud plan down to the %@ a month iCloud plan.",
        "That’s a savings of %@ every year.", "Cloudfull can save you %@ every year.", "%@ one time",
        "Apple charges you 12 times a year: %@ every month, %@ in a year.", "We charge you only one time: %@.",
        "Buy Cloudfull", "Buy once to delete, keep, share, organize, shrink videos, and more.",
        "Buy once to delete, keep, share, organize,\nshrink videos, and more.",
        "Buy once to delete,\nkeep, share, organize,\nshrink videos, and more.",
        "Buy once to keep, delete, share, shrink, and more.", "One time", "%@ once", "Buy now",
        "One payment. No subscription. Thanks for supporting a small business.",
        "One payment. No subscription.\nThanks for supporting a small business.",
        "Cloudfull can save you **%@** a year",
    ]

    @Test("Every new word is in all ten languages, with a comment, the same amounts, and no written money")
    func catalog() throws {
        let url = Self.repository.appendingPathComponent("Cloudfull/Localizable.xcstrings")
        let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url))
        for key in Self.keys {
            let entry = try #require(catalog.strings[key], "no entry: \(key)")
            #expect(entry.comment?.isEmpty == false, "no comment: \(key)")
            let amounts = key.components(separatedBy: "%@").count - 1
            for language in SavingsShots.languages {
                let value = entry.localizations?[language]?.stringUnit?.value
                if language == "en" && amounts < 2 { continue }
                let text = try #require(value, "\(language) misses: \(key)")
                if amounts == 2 {
                    for position in 1...2 {
                        #expect(text.components(separatedBy: "%\(position)$@").count == 2, "\(language): \(text)")
                    }
                } else {
                    #expect(text.components(separatedBy: "%@").count - 1 == amounts, "\(language): \(text)")
                }
                #expect(!text.contains("+"), "\(language): \(text)")
                #expect(text.range(of: #"\$\d"#, options: .regularExpression) == nil, "\(language): \(text)")
            }
        }
    }

    @Test("The app never draws Apple's logo")
    func noAppleLogo() throws {
        let app = Self.repository.appendingPathComponent("Cloudfull")
        let files = try #require(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil))
        var checked = 0
        for case let file as URL in files where file.pathExtension == "swift" {
            checked += 1
            let source = try String(contentsOf: file, encoding: .utf8)
            #expect(!source.contains("apple.logo") && !source.contains("\u{F8FF}"), "\(file.lastPathComponent)")
        }
        #expect(checked > 50)
    }
}
