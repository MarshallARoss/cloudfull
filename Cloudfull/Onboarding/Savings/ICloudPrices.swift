//
//  ICloudPrices.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// The iCloud+ storage tiers the numbers screen compares. `capacity` is in iCloud GB, which Apple counts in binary:
/// "iCloud storage tiers are counted in binary, base 2 where 1 GB = 1,073,741,824 bytes". So 2 TB is 2048 GB.
/// `free` is the 5 GB plan that every Apple Account has. Its price is 0 everywhere.
enum ICloudTier: CaseIterable, Sendable {
    case free, gb50, gb200, tb2, tb6, tb12

    /// One iCloud GB. Every comparison of a library with a plan uses it. A size of single files (the bin, "You
    /// cleared") stays in decimal GB, as iOS shows it.
    static let bytesPerGB: Int64 = 1_073_741_824

    var capacityBytes: Int64 { Int64(capacity) * Self.bytesPerGB }

    /// Capacity in iCloud GB: 5, 50, 200, 2048, 6144, 12288.
    var capacity: Int {
        switch self {
        case .free: return 5
        case .gb50: return 50
        case .gb200: return 200
        case .tb2: return 2_048
        case .tb6: return 6_144
        case .tb12: return 12_288
        }
    }

    /// The word the analytics keys use: `5GB`, `50GB`, `200GB`, `2TB`, `6TB`, `12TB`. The price table uses the same
    /// words as its keys, so never rename them.
    var analyticsName: String {
        switch self {
        case .free: return "5GB"
        case .gb50: return "50GB"
        case .gb200: return "200GB"
        case .tb2: return "2TB"
        case .tb6: return "6TB"
        case .tb12: return "12TB"
        }
    }

    /// The size as the person reads it: "200 GB", "2 TB". The two format strings are in the string catalog.
    var displaySize: String {
        if capacity >= 1_024 {
            let terabytes = capacity / 1_024
            return String(localized: "\(terabytes) TB")
        }
        return String(localized: "\(capacity) GB")
    }
}

/// One storefront's monthly prices in the storefront's own currency. A tier that is missing from `monthly` is not
/// sold there.
struct ICloudPriceEntry: Equatable, Sendable {
    let currency: String
    let monthly: [ICloudTier: Decimal]
}

/// The bundled iCloud+ price table (`icloud-prices.json`), built from Apple's public support page by
/// `scripts/icloud_prices.py`. The keys are ISO 3166-1 alpha-3 storefront codes, the same as
/// `Storefront.countryCode`. A storefront that is unknown or not in the table uses `fallback` ("USD default").
struct ICloudPriceTable: Sendable {
    /// The date the table was read. It must equal the JSON's `read_on` (a unit test checks this). After a rebuild
    /// with `scripts/icloud_prices.py`, set it to the new date.
    static let pricesAsOf = "2026-12-26"

    /// The table key that gets the euro prices when the product currency is EUR. The page names the euro area as one
    /// "Euro" row, and Germany carries it.
    static let euroReferenceKey = "DEU"

    /// The table key the lookup reports when it uses `fallback`.
    static let defaultKey = "default"

    /// The table key the lookup reports when the euro row replaces the storefront row.
    static let euroKey = "euro"

    /// Loaded once from the app bundle. The first read parses the file, so read it off the main actor. If the file is
    /// missing or damaged, this is a table with the USD default only and `readOn` empty. A unit test fails then.
    static let shared: ICloudPriceTable = loadBundled()

    let source: String
    let readOn: String
    let fallback: ICloudPriceEntry
    let storefronts: [String: ICloudPriceEntry]

    /// The euro prices, from the euro-area reference storefront. Nil when the table has no euro row.
    var euro: ICloudPriceEntry? {
        guard let row = storefronts[Self.euroReferenceKey], row.currency == "EUR" else { return nil }
        return row
    }

    /// The row for a storefront code, or `fallback` when the code is nil, empty or not in the table.
    /// `key` is the code that matched (upper case), or `"default"`.
    ///
    /// `productCurrency` is the currency StoreKit reports for the app's own products, when it is known. Apple's page
    /// still prints some storefronts in an old currency (Bulgaria in BGN, although Bulgaria uses the euro since
    /// 2026-01-01). `resolve` explains the rule. When the product currency is nil, the table row is used.
    func entry(forStorefront code: String?, productCurrency: String? = nil) -> (entry: ICloudPriceEntry, key: String) {
        let normalized = code?.trimmingCharacters(in: .whitespaces).uppercased() ?? ""
        let row: ICloudPriceEntry
        let key: String
        if let found = storefronts[normalized] {
            row = found
            key = normalized
        } else {
            row = fallback
            key = Self.defaultKey
        }
        return Self.resolve(row: row, key: key, euro: euro, usdDefault: fallback, productCurrency: productCurrency)
    }

    /// The currency rule, as a pure function. The table row wins unless StoreKit's product currency shows that the row
    /// is out of date:
    /// - the product currency is EUR and the row is not EUR: use the euro prices (key `"euro"`);
    /// - the product currency is USD and the row is not USD: use the USD default (key `"default"`);
    /// - otherwise (the same currency, any other currency, or an unknown currency): use the row.
    ///
    /// If the euro prices are missing (`euro` is nil), the row stays.
    static func resolve(row: ICloudPriceEntry, key: String, euro: ICloudPriceEntry?, usdDefault: ICloudPriceEntry,
                        productCurrency: String?) -> (entry: ICloudPriceEntry, key: String) {
        guard let currency = productCurrency?.trimmingCharacters(in: .whitespaces).uppercased(), !currency.isEmpty else {
            return (row, key)
        }
        if currency == "EUR", row.currency != "EUR", let euro {
            return (euro, euroKey)
        }
        if currency == "USD", row.currency != "USD" {
            return (usdDefault, defaultKey)
        }
        return (row, key)
    }

    // MARK: Loading

    /// Why a table file cannot be read.
    enum ParseError: Error, Equatable {
        case malformed(String)
    }

    /// Reads the table from JSON data (the shape `scripts/icloud_prices.py` writes). Prices are strings, parsed with
    /// the POSIX locale. A tier that is `null` or missing is not sold. Any damaged row fails the whole file.
    static func parse(_ data: Data) throws -> ICloudPriceTable {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ParseError.malformed("root")
        }
        guard let source = root["source"] as? String else { throw ParseError.malformed("source") }
        guard let readOn = root["read_on"] as? String else { throw ParseError.malformed("read_on") }
        guard let defaultObject = root["USD default"] as? [String: Any] else { throw ParseError.malformed("USD default") }
        let fallback = try parseEntry(defaultObject, where: "USD default")
        guard let rows = root["storefronts"] as? [String: Any] else { throw ParseError.malformed("storefronts") }
        var storefronts: [String: ICloudPriceEntry] = [:]
        for (code, value) in rows {
            guard let object = value as? [String: Any] else { throw ParseError.malformed(code) }
            storefronts[code] = try parseEntry(object, where: code)
        }
        return ICloudPriceTable(source: source, readOn: readOn, fallback: fallback, storefronts: storefronts)
    }

    private static func parseEntry(_ object: [String: Any], where label: String) throws -> ICloudPriceEntry {
        guard let currency = object["currency"] as? String, !currency.isEmpty else {
            throw ParseError.malformed("\(label) currency")
        }
        guard let monthly = object["monthly"] as? [String: Any] else { throw ParseError.malformed("\(label) monthly") }
        let posix = Locale(identifier: "en_US_POSIX")
        var prices: [ICloudTier: Decimal] = [:]
        for tier in ICloudTier.allCases where tier != .free {
            guard let raw = monthly[tier.analyticsName] else { continue }
            if raw is NSNull { continue }
            guard let text = raw as? String, let price = Decimal(string: text, locale: posix), price > 0 else {
                throw ParseError.malformed("\(label) \(tier.analyticsName)")
            }
            prices[tier] = price
        }
        return ICloudPriceEntry(currency: currency, monthly: prices)
    }

    private static func loadBundled() -> ICloudPriceTable {
        if let url = Bundle.main.url(forResource: "icloud-prices", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let table = try? parse(data) {
            return table
        }
        return ICloudPriceTable(source: "", readOn: "", fallback: builtInDefault, storefronts: [:])
    }

    /// The US prices, used only when the bundled file cannot be read.
    private static let builtInDefault = ICloudPriceEntry(currency: "USD", monthly: [
        .gb50: Decimal(string: "0.99", locale: Locale(identifier: "en_US_POSIX")) ?? 0,
        .gb200: Decimal(string: "2.99", locale: Locale(identifier: "en_US_POSIX")) ?? 0,
        .tb2: Decimal(string: "9.99", locale: Locale(identifier: "en_US_POSIX")) ?? 0,
        .tb6: Decimal(string: "29.99", locale: Locale(identifier: "en_US_POSIX")) ?? 0,
        .tb12: Decimal(string: "59.99", locale: Locale(identifier: "en_US_POSIX")) ?? 0,
    ])
}
