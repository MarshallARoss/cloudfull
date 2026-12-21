//
//  PriceTextTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// How a plan price reads (1.3.5): whole amounts without decimals, other amounts with them, in the product's own
/// currency format. Also the copy around it: " / month", and the lifetime line's wording.
@Suite("PriceText")
@MainActor
struct PriceTextTests {
    private func usd(_ value: Decimal) -> String {
        PriceText.format(value, style: .currency(code: "USD").locale(Locale(identifier: "en_US")))
    }

    @Test("A whole USD amount has no decimals; any other amount keeps them")
    func usdAmounts() {
        #expect(usd(1.00) == "$1")
        #expect(usd(10.00) == "$10")
        #expect(usd(100) == "$100")
        #expect(usd(2.99) == "$2.99")
        #expect(usd(9.99) == "$9.99")
        #expect(usd(2.5) == "$2.50")
    }

    @Test("Another locale and currency use their own symbol, order and separator")
    func otherLocales() {
        let eur = PriceText.format(1, style: .currency(code: "EUR").locale(Locale(identifier: "de_DE")))
        #expect(eur.contains("1") && eur.contains("€") && !eur.contains(","), "\(eur)")
        let eurCents = PriceText.format(2.99, style: .currency(code: "EUR").locale(Locale(identifier: "de_DE")))
        #expect(eurCents.contains("2,99") && eurCents.contains("€"), "\(eurCents)")
        let gbp = PriceText.format(10, style: .currency(code: "GBP").locale(Locale(identifier: "en_GB")))
        #expect(gbp == "£10", "\(gbp)")
        let yen = PriceText.format(150, style: .currency(code: "JPY").locale(Locale(identifier: "ja_JP")))
        #expect(yen.contains("150") && !yen.contains("."), "\(yen)")
    }

    @Test("The copy: ' / month' with spaces, the lifetime line reads 'Lifetime: $10 one payment.'")
    func copy() {
        #expect(PaywallCopy.perMonthSuffix == " / month")
        let line = String(format: PaywallCopy.lifetimeLine, usd(10)).trimmingCharacters(in: .whitespaces)
        #expect(line == "Lifetime: $10 one payment.")
        let monthly = usd(1) + PaywallCopy.perMonthSuffix
        #expect(monthly == "$1 / month")
    }

    @Test("The checkout value and analytics read the numeric price, not the text")
    func checkoutValueIsNumeric() {
        #expect(Entitlements.checkoutPrice(isMonthly: false, hasFreeTrialOffer: false, trialEligible: false, price: 10.00) == 10.00)
        #expect(Entitlements.checkoutPrice(isMonthly: true, hasFreeTrialOffer: false, trialEligible: false, price: 2.99) == 2.99)
        let src = (try? String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Cloudfull/Store/Entitlements.swift"), encoding: .utf8)) ?? ""
        #expect(src.contains("price: product.price)"), "the checkout value comes from product.price")
        #expect(!src.contains("priceText"), "no analytics path reads the display text")
    }
}
