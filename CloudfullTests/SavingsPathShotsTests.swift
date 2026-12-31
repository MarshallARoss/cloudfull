//
//  SavingsPathShotsTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import SwiftUI
@testable import Cloudfull

/// Picture tests of the savings screens. They draw only when `CLOUDFULL_SHOTS_DIR` is set. Each name is
/// `<language>-<screen>-<plan>-<phone>-<text size>.png`. The libraries are invented; the prices are the app's table.
@Suite("SavingsPathShotsTests", .serialized)
@MainActor
struct SavingsPathShotsTests {
    private static let screens: [(name: String, screen: OnboardingScreen)] = [
        ("1-pay", .savingsPay), ("2-goal", .savingsGoal), ("3-amount", .savingsAmount), ("3-chat", .savingsChat),
        ("4-pile", .savingsPile),
    ]

    /// `CLOUDFULL_SHOTS_SCREENS=3-chat,2-goal` draws only these screens.
    private static let only = ProcessInfo.processInfo.environment["CLOUDFULL_SHOTS_SCREENS"]
        .map { $0.split(separator: ",").map(String.init) }

    private func shoot(_ language: String, storefront: String, plans: [String], phones: [SavingsShots.Phone],
                       sizes: [(name: String, size: DynamicTypeSize)], screens: [String]? = nil) async throws {
        for library in SavingsShots.libraries where plans.contains(library.name) {
            let offer = try #require(SavingsShots.offer(library.gigabytes, storefront: storefront))
            let words = SavingsShots.words(language)
            for item in Self.screens where screens?.contains(item.name) != false && Self.only?.contains(item.name) != false {
                for phone in phones {
                    for size in sizes {
                        let name = "\(language)-\(storefront)-\(item.name)-\(library.name)-\(phone.label)-\(size.name).png"
                        await SavingsShots.draw(name, phone: phone, textSize: size.size) {
                            SavingsShots.screen(item.screen, offer: offer, words: words)
                        }
                    }
                }
            }
        }
    }

    private static let sizes: [(name: String, size: DynamicTypeSize)] = [("default", .large), ("largest", .accessibility5)]
    private static let phones = [SavingsShots.mini, SavingsShots.designed, SavingsShots.largest]

    @Test("Shots: English, German, Japanese and Spanish, every plan, phone and two text sizes")
    func shotScreens() async throws {
        guard SavingsShots.directory != nil else { return }
        for language in ["en", "de", "ja", "es"] {
            try await shoot(language, storefront: SavingsShots.storefronts[language] ?? "USA",
                            plans: ["2tb", "6tb", "12tb"], phones: Self.phones, sizes: Self.sizes)
        }
    }

    @Test("Shots: the other languages on the designed phone and the narrow one")
    func shotOtherLanguages() async throws {
        guard SavingsShots.directory != nil else { return }
        for language in ["es-419", "fr", "it", "ko", "pt-BR", "zh-Hans", "zh-Hant"] {
            try await shoot(language, storefront: SavingsShots.storefronts[language] ?? "USA", plans: ["2tb", "12tb"],
                            phones: [SavingsShots.mini, SavingsShots.designed], sizes: [("default", .large)])
        }
    }

    @Test("Shots: the whole page at the largest text size, on a window tall enough to show it")
    func shotWholePages() async throws {
        guard SavingsShots.directory != nil else { return }
        for language in ["en", "de", "ja", "es"] {
            let offer = try #require(SavingsShots.offer(9_000, storefront: SavingsShots.storefronts[language] ?? "USA"))
            let words = SavingsShots.words(language)
            for item in Self.screens {
                await SavingsShots.draw("\(language)-full-\(item.name)-12tb-375-largest.png", phone: SavingsShots.mini,
                                        height: 2_200, textSize: .accessibility5) {
                    SavingsShots.screen(item.screen, offer: offer, words: words)
                }
            }
        }
    }

    @Test("Shots: the two text sizes between the default and the largest")
    func shotMiddleSizes() async throws {
        guard SavingsShots.directory != nil else { return }
        for language in ["en", "de", "ja"] {
            try await shoot(language, storefront: SavingsShots.storefronts[language] ?? "USA", plans: ["2tb", "12tb"],
                            phones: [SavingsShots.mini, SavingsShots.designed],
                            sizes: [("xxxl", .xxxLarge), ("ax1", .accessibility1)])
        }
    }

    @Test("Shots: local prices")
    func shotLocalPrices() async throws {
        guard SavingsShots.directory != nil else { return }
        let one: [(String, DynamicTypeSize)] = [("default", .large)]
        for (language, storefront, plans) in [("en", "GBR", ["2tb", "6tb", "12tb"]), ("de", "DEU", ["2tb"]),
                                              ("ja", "JPN", ["2tb"]), ("es-419", "MEX", ["2tb"]), ("de", "CHE", ["2tb"])] {
            try await shoot(language, storefront: storefront, plans: plans, phones: [SavingsShots.designed], sizes: one,
                            screens: ["3-chat", "4-pile"])
        }
    }

    @Test("Shots: the longest amounts and the short phone")
    func shotLongAmounts() async throws {
        guard SavingsShots.directory != nil else { return }
        for storefront in ["IDN", "VNM", "TZA", "COL", "KOR", "CHL"] {
            try await shoot("en", storefront: storefront, plans: ["12tb"], phones: [SavingsShots.mini],
                            sizes: [("default", .large)])
        }
        try await shoot("de", storefront: "DEU", plans: ["2tb"], phones: [SavingsShots.se], sizes: [("default", .large)])
    }
}
