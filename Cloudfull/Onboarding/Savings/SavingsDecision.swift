//
//  SavingsDecision.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// What the flow knows about the savings path before the paywall is due: the offer to show, or the reason to skip.
/// Held in memory only (`OnboardingFlowState.savingsDecision`). A person's library numbers never go to disk.
enum SavingsDecision: Equatable {
    case show(SavingsOffer)
    case skip(SavingsSkipReason)
}

/// The result of one `paywallDue`, for analytics (`savingsPath.due`, `savingsPath.skip.<reason>`,
/// `savingsPath.outcome`).
enum SavingsDueOutcome: Equatable {
    case shown(SavingsOffer, SavingsVariant)
    case skipped(SavingsSkipReason)
}

/// What the store reads from StoreKit to pick the price row: the storefront's ISO 3166-1 alpha-3 code and, when the
/// app's products are loaded, the currency StoreKit reports for them. Either can be nil. A nil code uses the USD
/// default row (never a skip).
struct SavingsStorefrontRead: Equatable, Sendable {
    var countryCode: String?
    var productCurrency: String?
}

extension SavingsDecision {
    /// The pure decision: the estimate, the storefront read, the price table and the one-time products in; show or
    /// skip out. The order is fixed (the first reason wins). A run with no estimate is `notReady`. `product` gives the
    /// loaded one-time product of a plan, or nil.
    static func make(run: LibraryEstimateRun, storefront: SavingsStorefrontRead?, table: ICloudPriceTable,
                     product: (ICloudTier) -> SavingsProduct?) -> SavingsDecision {
        guard let estimate = run.estimate else { return .skip(.notReady) }
        // A damaged or missing price file leaves only the built-in US prices: show them to a US storefront only.
        if table.readOn.isEmpty, storefront?.countryCode?.uppercased() != "USA" { return .skip(.notReady) }
        // The first read of the row decides the plan: the sizes of the plans do not depend on the price.
        var row = table.entry(forStorefront: storefront?.countryCode, productCurrency: storefront?.productCurrency)
        let numbers: SavingsNumbers
        switch SavingsMath.offer(estimate: estimate, prices: row.entry, pricesKey: row.key) {
        case .success(let value): numbers = value
        case .failure(let reason): return .skip(reason)
        }
        if numbers.fits.capacity <= ICloudTier.gb200.capacity { return .skip(.underTwoTB) }
        guard let product = product(numbers.fits) else { return .skip(.noProduct) }
        let currency = product.priceFormatStyle.currencyCode
        // The row again, with the currency of the price that will be shown next to Apple's.
        row = table.entry(forStorefront: storefront?.countryCode, productCurrency: currency)
        guard row.entry.currency == currency else { return .skip(.otherCurrency) }
        guard case .success(let final) = SavingsMath.offer(estimate: estimate, prices: row.entry, pricesKey: row.key),
              final.smaller != .free,
              row.entry.monthly[final.fits] != nil, row.entry.monthly[final.smaller] != nil else { return .skip(.notReady) }
        return .show(SavingsOffer(numbers: final, product: product))
    }
}
