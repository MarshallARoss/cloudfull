//
//  SavingsTestSupport.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
@testable import Cloudfull

/// The offer, the product and the price table the savings path tests share. No StoreKit.
enum SavingsTest {

    static func decimal(_ text: String) -> Decimal { Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) ?? -1 }

    /// The US list prices of the one-time unlocks.
    static func usPrice(_ tier: ICloudTier) -> String {
        switch tier {
        case .tb6: "29.99"
        case .tb12: "59.99"
        default: "9.99"
        }
    }

    static func product(_ tier: ICloudTier = .tb2, price: String? = nil, currency: String = "USD",
                        locale: String = "en_US") -> SavingsProduct {
        let amount = decimal(price ?? usPrice(tier))
        let style = Decimal.FormatStyle.Currency(code: currency, locale: Locale(identifier: locale))
        return SavingsProduct(id: StoreProducts.oneTimeID(forPlan: tier.analyticsName), price: amount,
                              displayPrice: amount.formatted(style), priceFormatStyle: style)
    }

    static func row(_ currency: String, _ gb50: String, _ gb200: String, _ tb2: String, _ tb6: String,
                    _ tb12: String) -> ICloudPriceEntry {
        ICloudPriceEntry(currency: currency, monthly: [.gb50: decimal(gb50), .gb200: decimal(gb200), .tb2: decimal(tb2),
                                                       .tb6: decimal(tb6), .tb12: decimal(tb12)])
    }

    static var us: ICloudPriceEntry { row("USD", "0.99", "2.99", "9.99", "29.99", "59.99") }
    static var japan: ICloudPriceEntry { row("JPY", "150", "450", "1500", "4500", "9000") }

    static var table: ICloudPriceTable {
        ICloudPriceTable(source: "test", readOn: "test", fallback: us, storefronts: ["USA": us, "JPN": japan])
    }

    /// A finished estimate of a library of `gigabytes` iCloud GB.
    static func run(_ gigabytes: Double, ms: Int = 1200) -> LibraryEstimateRun {
        LibraryEstimateRun(estimate: LibraryEstimate(photos: 44_801, videos: 3_412,
                                                     bytes: Int64(gigabytes * Double(ICloudTier.bytesPerGB))),
                           failure: nil, milliseconds: ms)
    }

    /// A 1,000 GB library in the US: the 2 TB plan, then 200 GB. A year of Apple is $120, the saving $84.
    static var offer: SavingsOffer {
        SavingsOffer(numbers: SavingsNumbers(
            libraryGB: 1_000, photos: 44_801, videos: 3_412, fits: .tb2, smaller: .gb200, deleteGB: 860,
            currency: "USD", digits: 0, pricesKey: "USA", yearlyCost: 120, yearlySaving: 84,
            appleMonth: decimal("9.99"), nextMonth: decimal("2.99")), product: product(.tb2))
    }
}
