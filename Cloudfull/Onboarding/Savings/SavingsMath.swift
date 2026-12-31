//
//  SavingsMath.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// Why the savings path does not show. Each reason is an analytics word (`savingsPath.skip.<reason>`), so never rename
/// the cases. It conforms to `Error` because `SavingsMath.offer` returns it as the failure of a `Result`.
enum SavingsSkipReason: String, Error, Sendable, CaseIterable {
    /// The library is 50 GB (binary) or less.
    case underFifty
    /// No sold tier is big enough (above 12 TB).
    case overMax
    /// The library fits the 200 GB plan or a smaller one: the path is for the 2 TB plan and up.
    case underTwoTB
    /// The one-time product of the needed plan is not loaded.
    case noProduct
    /// The price row and the product are in different currencies.
    case otherCurrency
    /// Photos access is not full, so the app reads no numbers.
    case noFullAccess
    /// The estimate is missing, too coarse, or late.
    case notReady
}

/// The numbers of the savings path, the paywall band and "About X GB to go". Every amount of money comes from the
/// ROUNDED yearly prices, so no two shown amounts disagree. The GB to delete comes from the exact bytes.
struct SavingsNumbers: Equatable, Sendable {
    /// The library size in iCloud GB (binary), rounded, and kept on the same side of each plan as the exact size.
    let libraryGB: Int
    let photos: Int
    let videos: Int
    /// The cheapest tier that holds the library.
    let fits: ICloudTier
    /// The next smaller tier. The person can reach it by deleting `deleteGB`.
    let smaller: ICloudTier
    /// In GB of file size (decimal), not in iCloud GB as `libraryGB`.
    let deleteGB: Int
    /// ISO 4217 code of the storefront's price row.
    let currency: String
    /// Decimals of Apple's year and of the saving: 0, or 2 for a currency with small unit prices.
    let digits: Int
    /// The table key the prices came from (`USA`, `JPN`, ..., `default`, `euro`).
    let pricesKey: String
    /// The rounded yearly price of the `fits` tier.
    let yearlyCost: Decimal
    /// The rounded yearly price of `fits` minus the rounded yearly price of `smaller`.
    let yearlySaving: Decimal
    /// Apple's price of one month, exact, for `fits` and for `smaller`.
    let appleMonth: Decimal
    let nextMonth: Decimal
}

/// What the app needs of the one-time product that the savings path and the price screen sell.
struct SavingsProduct: Equatable, Sendable {
    let id: String
    let price: Decimal
    let displayPrice: String
    let priceFormatStyle: Decimal.FormatStyle.Currency
}

/// The path's yearly saving as the price screen's band shows it: the amount as text, and the currency it is in.
struct SavingsPathBand: Equatable, Sendable {
    let amount: String
    let currency: String
}

/// The numbers together with the product that is sold after them. Every text of the path comes from here, in the
/// product's own number style.
@dynamicMemberLookup
struct SavingsOffer: Equatable, Sendable {
    let numbers: SavingsNumbers
    let product: SavingsProduct

    subscript<Value>(dynamicMember keyPath: KeyPath<SavingsNumbers, Value>) -> Value { numbers[keyPath: keyPath] }

    /// The saving for the band of the price that follows the path.
    var band: SavingsPathBand { SavingsPathBand(amount: savingText, currency: product.priceFormatStyle.currencyCode) }
    /// Our one-time price.
    var ourPrice: String { PriceText.offer(product.price, style: product.priceFormatStyle) }
    /// One of Apple's month prices, `appleMonth` or `nextMonth`.
    func month(_ amount: Decimal) -> String { PriceText.offer(amount, style: product.priceFormatStyle) }
    /// Apple's year of the needed plan.
    var yearText: String { PriceText.offer(numbers.yearlyCost, style: product.priceFormatStyle, digits: numbers.digits) }
    /// The yearly saving: the headline of the path, and the band of the price after it.
    var savingText: String { PriceText.offer(numbers.yearlySaving, style: product.priceFormatStyle, digits: numbers.digits) }
}

/// The pure money math of the savings path. Foundation only.
enum SavingsMath {
    /// Bytes as iCloud GB (binary).
    static func gigabytes(_ bytes: Int64) -> Double { Double(max(bytes, 0)) / Double(ICloudTier.bytesPerGB) }

    /// The rounded library size in whole iCloud GB: 5 GB steps under 100 GB, 10 GB steps from 100 GB.
    /// Ties round up (86.9 gives 85, 87.5 gives 90, 97.5 gives 100, 312.4 gives 310).
    static func shownGB(bytes: Int64) -> Int {
        let gigabytes = gigabytes(bytes)
        if gigabytes < 100 {
            return 5 * Int((gigabytes / 5).rounded(.toNearestOrAwayFromZero))
        }
        return 10 * Int((gigabytes / 10).rounded(.toNearestOrAwayFromZero))
    }

    /// The size the screen shows for a library that needs the plan `fits`. The exact bytes pick the plan; the rounded
    /// number must not contradict it. So it stays above the smaller plan and not above `fits` (a multiple of 5 both
    /// times): 200.4 GB shows 205 (it needs 2 TB), and 2047 GB shows 2045 (2 TB holds it).
    static func shownGB(bytes: Int64, above smallerCapacity: Int, upTo capacity: Int) -> Int {
        min(max(shownGB(bytes: bytes), 5 * (smallerCapacity / 5 + 1)), 5 * (capacity / 5))
    }

    /// The one "how much to delete" of the app: the offer's `deleteGB` and "About X GB to go" on "You cleared". `excess` is the exact bytes over the plan. The result is in the GB of file sizes
    /// (1,000,000,000 bytes), as the app counts every deleted byte (`Fmt.bytes`), rounded up to the next 5. So a person
    /// who clears this much fits the plan. Nothing over gives 0.
    static func deleteGB(excess: Int64) -> Int {
        guard excess > 0 else { return 0 }
        return 5 * Int((excess - 1) / 5_000_000_000 + 1)
    }

    /// The decimals a currency shows. JPY and KRW have no minor unit, so they use 0. A currency where a year of the
    /// 50 GB plan costs under 10 units uses 2. Every other currency uses 0.
    static func digits(for entry: ICloudPriceEntry) -> Int {
        if entry.currency == "JPY" || entry.currency == "KRW" { return 0 }
        guard let fifty = entry.monthly[.gb50] else { return 0 }
        return fifty * 12 >= 10 ? 0 : 2
    }

    /// The yearly price of a tier: 12 times the monthly price, rounded half up to `digits` decimals. The free tier
    /// costs 0. A tier the storefront does not sell also gives 0 (the caller never asks for one).
    static func yearly(_ tier: ICloudTier, in entry: ICloudPriceEntry, digits: Int) -> Decimal {
        guard tier != .free, let monthly = entry.monthly[tier] else { return 0 }
        var year = monthly * 12
        var rounded = Decimal()
        NSDecimalRound(&rounded, &year, digits, .plain)
        return rounded
    }

    /// The tiers a price row sells, smallest first. The free tier always counts as sold.
    static func sold(in prices: ICloudPriceEntry) -> [ICloudTier] {
        ICloudTier.allCases.filter { $0 == .free || prices.monthly[$0] != nil }
    }

    /// The next smaller tier a price row sells.
    static func smaller(than tier: ICloudTier, in prices: ICloudPriceEntry) -> ICloudTier {
        sold(in: prices).last(where: { $0.capacity < tier.capacity }) ?? .free
    }

    /// Builds the offer, or says why the screen does not show.
    static func offer(estimate: LibraryEstimate, prices: ICloudPriceEntry, pricesKey: String) -> Result<SavingsNumbers, SavingsSkipReason> {
        // The exact bytes decide the plan. The rounded number comes after.
        if estimate.bytes <= ICloudTier.gb50.capacityBytes { return .failure(.underFifty) }
        // `allCases` runs from the smallest to the largest tier.
        guard let fits = sold(in: prices).first(where: { $0.capacityBytes >= estimate.bytes }) else { return .failure(.overMax) }
        let smaller = smaller(than: fits, in: prices)
        let library = shownGB(bytes: estimate.bytes, above: smaller.capacity, upTo: fits.capacity)
        let places = digits(for: prices)
        let yearlyCost = yearly(fits, in: prices, digits: places)
        let yearlySaving = yearlyCost - yearly(smaller, in: prices, digits: places)
        return .success(SavingsNumbers(
            libraryGB: library,
            photos: estimate.photos,
            videos: estimate.videos,
            fits: fits,
            smaller: smaller,
            // From the exact bytes, not from the rounded library.
            deleteGB: deleteGB(excess: estimate.bytes - smaller.capacityBytes),
            currency: prices.currency,
            digits: places,
            pricesKey: pricesKey,
            yearlyCost: yearlyCost,
            yearlySaving: yearlySaving,
            appleMonth: prices.monthly[fits] ?? 0,
            nextMonth: prices.monthly[smaller] ?? 0
        ))
    }
}
