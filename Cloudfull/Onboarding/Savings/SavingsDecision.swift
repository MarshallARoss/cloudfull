//
//  SavingsDecision.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// What the flow knows about the numbers screen before the paywall is due: the offer to show, or the reason to skip.
/// Held in memory only (`OnboardingFlowState.savingsDecision`). A person's library numbers never go to disk.
enum SavingsDecision: Equatable {
    case show(SavingsOffer)
    case skip(SavingsSkipReason)
}

/// The result of one `paywallDue`, for analytics (`savings.paywallDue`, `savings.skip.<reason>`, `savings.outcome`).
enum SavingsDueOutcome: Equatable {
    case shown(SavingsOffer)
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
    /// The pure decision: the estimate, the storefront read and the price table in; show or skip out. A run with no
    /// estimate is `notReady`. The price row never causes a skip, except a damaged price file outside the US.
    static func make(run: LibraryEstimateRun, storefront: SavingsStorefrontRead?, table: ICloudPriceTable) -> SavingsDecision {
        guard let estimate = run.estimate else { return .skip(.notReady) }
        // A damaged or missing price file leaves only the built-in US prices: show them to a US storefront only.
        if table.readOn.isEmpty, storefront?.countryCode?.uppercased() != "USA" { return .skip(.notReady) }
        let row = table.entry(forStorefront: storefront?.countryCode, productCurrency: storefront?.productCurrency)
        switch SavingsMath.offer(estimate: estimate, prices: row.entry, pricesKey: row.key) {
        case .success(let offer): return .show(offer)
        case .failure(let reason): return .skip(reason)
        }
    }
}
