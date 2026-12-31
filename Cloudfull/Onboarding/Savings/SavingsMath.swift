//
//  SavingsMath.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// Why the numbers screen does not show. Each reason is an analytics word (`savings.skip.<reason>`), so never rename
/// the cases. It conforms to `Error` because `SavingsMath.offer` returns it as the failure of a `Result`.
enum SavingsSkipReason: String, Error, Sendable, CaseIterable {
    /// The library is 50 GB (binary) or less.
    case underFifty
    /// No sold tier is big enough (above 12 TB).
    case overMax
    /// Photos access is not full, so the app reads no numbers.
    case noFullAccess
    /// The estimate is missing, too coarse, or late.
    case notReady
}

/// Everything the numbers screen and the paywall band show. Every amount comes from the ROUNDED library size and the
/// ROUNDED yearly prices, so no two shown numbers disagree.
struct SavingsOffer: Equatable, Sendable {
    /// The shown library size in iCloud GB (binary), rounded, and kept on the same side of each plan as the exact size.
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
    /// Decimals shown in `money`: 0, or 2 for a currency with small unit prices.
    let digits: Int
    /// The table key the prices came from (`USA`, `JPN`, ..., `default`, `euro`).
    let pricesKey: String
    /// The rounded yearly price of the `fits` tier.
    let yearlyCost: Decimal
    /// The rounded yearly price of `fits` minus the rounded yearly price of `smaller`.
    let yearlySaving: Decimal

    /// The cost of the `fits` tier for 1, 5 or 10 years.
    func cost(years: Int) -> Decimal { yearlyCost * Decimal(years) }

    /// The saving for 1, 5 or 10 years. It equals the cost minus the cost of the `smaller` tier.
    func saving(years: Int) -> Decimal { yearlySaving * Decimal(years) }

    /// An amount in the storefront's currency, in the phone's number style (`locale`). The symbol comes from the
    /// currency code, never from a hard-coded character. No thousands separator: "$1200" (owner, 2026-12-30).
    func money(_ amount: Decimal, locale: Locale = .current) -> String {
        let style: Decimal.FormatStyle.Currency = .currency(code: currency)
            .grouping(.never)
            .precision(.fractionLength(digits))
            .locale(locale)
        return amount.formatted(style)
    }

    /// The saving of the picked years as text: the headline of the numbers screen, and the band of the price after it.
    func savingText(years: Int) -> String { money(saving(years: years)) }
}

/// The pure money math of the numbers screen (spec section 3). Foundation only.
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

    /// The GB to delete to fit the smaller tier, in the GB of file sizes (1,000,000,000 bytes), as the app counts every
    /// deleted byte (`Fmt.bytes`). The excess is taken from the larger of the exact bytes and the shown iCloud size,
    /// and the result is the next multiple of 5 strictly above it. So a person who clears this much fits the plan.
    static func deleteGB(library: Int, smallerCapacity: Int, bytes: Int64 = 0) -> Int {
        let shown = Int64(library) * ICloudTier.bytesPerGB
        let excess = max(max(bytes, shown) - Int64(smallerCapacity) * ICloudTier.bytesPerGB, 0)
        return 5 * (Int(excess / 5_000_000_000) + 1)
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

    /// Builds the offer, or says why the screen does not show.
    static func offer(estimate: LibraryEstimate, prices: ICloudPriceEntry, pricesKey: String) -> Result<SavingsOffer, SavingsSkipReason> {
        // The exact bytes decide the plan. The rounded number comes after.
        if estimate.bytes <= ICloudTier.gb50.capacityBytes { return .failure(.underFifty) }
        // The free tier always counts as sold. `allCases` runs from the smallest to the largest tier.
        let sold = ICloudTier.allCases.filter { $0 == .free || prices.monthly[$0] != nil }
        guard let fits = sold.first(where: { $0.capacityBytes >= estimate.bytes }) else { return .failure(.overMax) }
        let smaller = sold.last(where: { $0.capacity < fits.capacity }) ?? .free
        let library = shownGB(bytes: estimate.bytes, above: smaller.capacity, upTo: fits.capacity)
        let places = digits(for: prices)
        let yearlyCost = yearly(fits, in: prices, digits: places)
        let yearlySaving = yearlyCost - yearly(smaller, in: prices, digits: places)
        return .success(SavingsOffer(
            libraryGB: library,
            photos: estimate.photos,
            videos: estimate.videos,
            fits: fits,
            smaller: smaller,
            deleteGB: deleteGB(library: library, smallerCapacity: smaller.capacity, bytes: estimate.bytes),
            currency: prices.currency,
            digits: places,
            pricesKey: pricesKey,
            yearlyCost: yearlyCost,
            yearlySaving: yearlySaving
        ))
    }
}
