//
//  ICloudPricesTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// The bundled iCloud+ price table (1.3.12): the file loads, the rows are sound, the lookup falls back to the USD
/// default, and the product-currency rule fixes storefronts that Apple's page still prints in an old currency.
@Suite("ICloudPrices")
struct ICloudPricesTests {
    private let table = ICloudPriceTable.shared

    private func price(_ text: String) -> Decimal {
        Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) ?? -1
    }

    // MARK: The bundled file

    @Test("The bundled file loads: source, a USD default, and 175 storefronts")
    func loads() {
        #expect(!table.source.isEmpty, "the bundled icloud-prices.json must be in the app bundle")
        #expect(table.fallback.currency == "USD")
        #expect(table.storefronts.count == 175)
    }

    @Test("pricesAsOf equals the file's read_on")
    func pricesAsOf() {
        #expect(ICloudPriceTable.pricesAsOf == table.readOn)
        #expect(!table.readOn.isEmpty)
    }

    @Test("The USD default is the US row")
    func defaultIsUS() {
        #expect(table.fallback == table.storefronts["USA"])
        #expect(table.fallback.monthly[.gb50] == price("0.99"))
        #expect(table.fallback.monthly[.gb200] == price("2.99"))
        #expect(table.fallback.monthly[.tb2] == price("9.99"))
        #expect(table.fallback.monthly[.tb6] == price("29.99"))
        #expect(table.fallback.monthly[.tb12] == price("59.99"))
    }

    @Test("Every entry has a valid ISO 4217 currency, a 50 GB and a 200 GB price, and rising prices")
    func entriesAreSound() {
        let valid = Set(Locale.Currency.isoCurrencies.map(\.identifier))
        var entries = Array(table.storefronts)
        entries.append(("default", table.fallback))
        for (code, row) in entries {
            #expect(valid.contains(row.currency), "\(code) \(row.currency)")
            #expect(row.monthly[.gb50] != nil, "\(code) 50 GB")
            #expect(row.monthly[.gb200] != nil, "\(code) 200 GB")
            let prices = ICloudTier.allCases.compactMap { row.monthly[$0] }
            #expect(prices == prices.sorted(), "\(code) prices rise")
            #expect(prices.allSatisfy { $0 > 0 }, "\(code) positive")
            #expect(row.monthly[.free] == nil, "\(code) free is never in the table")
        }
    }

    @Test("Storefront keys are three upper-case letters")
    func keysAreAlpha3() {
        for code in table.storefronts.keys {
            #expect(code.count == 3 && code == code.uppercased(), "\(code)")
        }
    }

    @Test("Known rows hold the values Apple printed")
    func knownRows() {
        let brazil = table.storefronts["BRA"]
        #expect(brazil?.currency == "BRL")
        #expect(brazil?.monthly[.gb50] == price("5.90"))
        #expect(brazil?.monthly[.tb12] == price("399.90"))
        let japan = table.storefronts["JPN"]
        #expect(japan?.currency == "JPY")
        #expect(japan?.monthly[.gb200] == price("540"))
        #expect(table.storefronts["GBR"]?.monthly[.tb2] == price("8.99"))
        #expect(table.storefronts["KOR"]?.currency == "KRW")
        #expect(table.storefronts["IND"]?.monthly[.gb50] == price("75"))
    }

    @Test("Euro-area storefronts share the euro row, and Kosovo bills in USD")
    func euroAndKosovo() {
        for code in ["DEU", "FRA", "ITA", "ESP", "NLD", "HRV"] {
            let row = table.storefronts[code]
            #expect(row?.currency == "EUR", "\(code)")
            #expect(row?.monthly == table.storefronts["DEU"]?.monthly, "\(code)")
        }
        #expect(table.storefronts["XKS"]?.currency == "USD")
        #expect(table.euro == table.storefronts["DEU"])
    }

    // MARK: Lookup

    @Test("A known code returns its row and its key, in any case")
    func lookup() {
        let japan = table.entry(forStorefront: "JPN")
        #expect(japan.key == "JPN")
        #expect(japan.entry.currency == "JPY")
        #expect(table.entry(forStorefront: "jpn").key == "JPN")
        #expect(table.entry(forStorefront: " USA ").key == "USA")
    }

    @Test("An unknown, empty or nil code returns the USD default")
    func lookupFallsBack() {
        for code in [nil, "", "ZZZ", "XX"] as [String?] {
            let found = table.entry(forStorefront: code)
            #expect(found.key == "default")
            #expect(found.entry == table.fallback)
        }
    }

    // MARK: The product-currency rule (pure function)

    private let bulgariaRow = ICloudPriceEntry(currency: "BGN", monthly: [.gb50: 1.99, .gb200: 5.99])
    private let euroRow = ICloudPriceEntry(currency: "EUR", monthly: [.gb50: 0.99, .gb200: 2.99])
    private let usdRow = ICloudPriceEntry(currency: "USD", monthly: [.gb50: 0.99, .gb200: 2.99])

    @Test("resolve: a EUR product on a non-EUR row uses the euro prices")
    func resolveEuro() {
        let result = ICloudPriceTable.resolve(row: bulgariaRow, key: "BGR", euro: euroRow, usdDefault: usdRow, productCurrency: "EUR")
        #expect(result.entry == euroRow)
        #expect(result.key == "euro")
        let lower = ICloudPriceTable.resolve(row: bulgariaRow, key: "BGR", euro: euroRow, usdDefault: usdRow, productCurrency: " eur ")
        #expect(lower.entry == euroRow)
    }

    @Test("resolve: an unknown product currency uses the table row")
    func resolveUnknown() {
        let result = ICloudPriceTable.resolve(row: bulgariaRow, key: "BGR", euro: euroRow, usdDefault: usdRow, productCurrency: nil)
        #expect(result.entry == bulgariaRow)
        #expect(result.key == "BGR")
        let empty = ICloudPriceTable.resolve(row: bulgariaRow, key: "BGR", euro: euroRow, usdDefault: usdRow, productCurrency: "")
        #expect(empty.entry == bulgariaRow)
    }

    @Test("resolve: a USD product on a USD row keeps the row; on a non-USD row uses the USD default")
    func resolveUSD() {
        let same = ICloudPriceTable.resolve(row: usdRow, key: "USA", euro: euroRow, usdDefault: usdRow, productCurrency: "USD")
        #expect(same.entry == usdRow)
        #expect(same.key == "USA")
        let other = ICloudPriceTable.resolve(row: bulgariaRow, key: "BGR", euro: euroRow, usdDefault: usdRow, productCurrency: "USD")
        #expect(other.entry == usdRow)
        #expect(other.key == "default")
    }

    @Test("resolve: a matching or other currency keeps the row")
    func resolveKeepsRow() {
        let matching = ICloudPriceTable.resolve(row: euroRow, key: "DEU", euro: euroRow, usdDefault: usdRow, productCurrency: "EUR")
        #expect(matching.entry == euroRow)
        #expect(matching.key == "DEU")
        let other = ICloudPriceTable.resolve(row: bulgariaRow, key: "BGR", euro: euroRow, usdDefault: usdRow, productCurrency: "GBP")
        #expect(other.entry == bulgariaRow)
        #expect(other.key == "BGR")
    }

    @Test("resolve: with no euro prices a EUR product keeps the row")
    func resolveWithoutEuro() {
        let result = ICloudPriceTable.resolve(row: bulgariaRow, key: "BGR", euro: nil, usdDefault: usdRow, productCurrency: "EUR")
        #expect(result.entry == bulgariaRow)
    }

    @Test("Lookup: BGR with a EUR product gives the euro prices; BGR with no currency gives the row; USA with USD gives the row")
    func lookupWithProductCurrency() throws {
        let bulgariaEuro = table.entry(forStorefront: "BGR", productCurrency: "EUR")
        #expect(bulgariaEuro.entry.currency == "EUR")
        #expect(bulgariaEuro.entry == table.euro)
        #expect(bulgariaEuro.key == "euro")

        let bulgariaUnknown = table.entry(forStorefront: "BGR", productCurrency: nil)
        #expect(bulgariaUnknown.entry == table.storefronts["BGR"])
        #expect(bulgariaUnknown.entry.currency == "BGN")
        #expect(bulgariaUnknown.key == "BGR")

        let usa = table.entry(forStorefront: "USA", productCurrency: "USD")
        #expect(usa.entry == table.storefronts["USA"])
        #expect(usa.key == "USA")

        // The euro prices make a sound offer.
        let estimate = LibraryEstimate(photos: 10, videos: 10, bytes: 85 * ICloudTier.bytesPerGB)
        let offer = try SavingsMath.offer(estimate: estimate, prices: bulgariaEuro.entry, pricesKey: bulgariaEuro.key).get()
        #expect(offer.currency == "EUR")
        #expect(offer.yearlySaving == 24)
    }

    @Test("Lookup: an unknown storefront with a EUR product uses the euro prices")
    func unknownStorefrontWithEuroProduct() {
        let found = table.entry(forStorefront: nil, productCurrency: "EUR")
        #expect(found.entry == table.euro)
        #expect(found.key == "euro")
    }

    // MARK: Parsing

    private func json(_ body: String) -> Data { Data(body.utf8) }

    private let valid = """
    {
     "source": "https://example.com",
     "read_on": "2026-12-26",
     "USD default": { "currency": "USD", "monthly": { "50GB": "0.99", "200GB": "2.99", "2TB": "9.99", "6TB": null, "12TB": "59.99" } },
     "storefronts": {
      "BRA": { "currency": "BRL", "monthly": { "50GB": "5.90", "200GB": "19.90", "2TB": "66.90", "6TB": "199.90", "12TB": "399.90" } }
     }
    }
    """

    @Test("parse reads strings as exact decimals; null is a tier that is not sold")
    func parseValid() throws {
        let parsed = try ICloudPriceTable.parse(json(valid))
        #expect(parsed.source == "https://example.com")
        #expect(parsed.readOn == "2026-12-26")
        #expect(parsed.fallback.monthly[.tb6] == nil)
        #expect(parsed.fallback.monthly[.tb12] == price("59.99"))
        #expect(parsed.storefronts["BRA"]?.monthly[.gb50] == price("5.90"))
        #expect(parsed.storefronts.count == 1)
    }

    @Test("parse rejects damaged files")
    func parseInvalid() {
        #expect(throws: (any Error).self) { try ICloudPriceTable.parse(json("[]")) }
        #expect(throws: (any Error).self) { try ICloudPriceTable.parse(json("not json")) }
        #expect(throws: (any Error).self) { try ICloudPriceTable.parse(json(valid.replacingOccurrences(of: "\"read_on\": \"2026-12-26\",", with: ""))) }
        #expect(throws: (any Error).self) { try ICloudPriceTable.parse(json(valid.replacingOccurrences(of: "\"5.90\"", with: "\"five\""))) }
        #expect(throws: (any Error).self) { try ICloudPriceTable.parse(json(valid.replacingOccurrences(of: "\"5.90\"", with: "5.9"))) }
        #expect(throws: (any Error).self) { try ICloudPriceTable.parse(json(valid.replacingOccurrences(of: "\"BRL\"", with: "\"\""))) }
    }
}
