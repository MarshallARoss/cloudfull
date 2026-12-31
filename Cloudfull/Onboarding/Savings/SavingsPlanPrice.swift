//
//  SavingsPlanPrice.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// One person, one price (1.3.15). The one-time price follows the Apple plan that the library needs, for everybody,
/// also for a person who never sees the savings path. Only the plan's name is saved, never a size or an amount.
///
/// Every finished size estimate writes the plan, until the person has seen an amount (a price screen, or a step of the
/// path). From then on the saved plan stays, so a later estimate never shows this person a higher price.
enum SavingsPlanPrice {
    /// The plan word that picks the one-time product: `2TB`, `6TB` or `12TB`.
    static var planKey: String { OnboardingFlowStore.savingsPlanKey }
    /// True once this person has seen an amount.
    static let shownKey = "savings.price.shown.v1"
    /// The plan of the library as the path last showed it: the band of a later price screen tells the same saving.
    static let seenPlanKey = "savings.path.seenPlan.v1"

    /// The priced plan of a library. 2 TB or less, and a library no sold plan holds, take the 2 TB price.
    static func plan(forBytes bytes: Int64) -> ICloudTier {
        if bytes <= ICloudTier.tb2.capacityBytes { return .tb2 }
        if bytes <= ICloudTier.tb6.capacityBytes { return .tb6 }
        return bytes <= ICloudTier.tb12.capacityBytes ? .tb12 : .tb2
    }

    static func savedPlan(_ defaults: UserDefaults) -> ICloudTier? {
        defaults.string(forKey: planKey).flatMap(tier(named:))
    }

    static func tier(named word: String) -> ICloudTier? {
        [ICloudTier.tb2, .tb6, .tb12].first { $0.analyticsName == word }
    }

    /// The plan whose product sells to a person whose library needs `fits`: never above what they were shown.
    static func priceTier(for fits: ICloudTier, defaults: UserDefaults) -> ICloudTier {
        guard defaults.bool(forKey: shownKey), let saved = savedPlan(defaults), saved.capacity < fits.capacity else {
            return fits
        }
        return saved
    }

    /// A finished size estimate.
    static func note(bytes: Int64, defaults: UserDefaults) {
        guard !defaults.bool(forKey: shownKey) else { return }
        defaults.set(plan(forBytes: bytes).analyticsName, forKey: planKey)
    }

    /// The person sees the price of this one-time product.
    static func noteShown(productID: String, defaults: UserDefaults) {
        let shown: ICloudTier = switch productID {
        case StoreProducts.lifetime2999: .tb6
        case StoreProducts.lifetime5999: .tb12
        default: .tb2
        }
        // Lower only: a fallback product that costs less is now the price this person knows.
        if let saved = savedPlan(defaults), saved.capacity <= shown.capacity {
            defaults.set(true, forKey: shownKey)
            return
        }
        defaults.set(shown.analyticsName, forKey: planKey)
        defaults.set(true, forKey: shownKey)
    }

    /// The path shows its first amount to a person whose library needs `fits`.
    static func notePathStarted(fits: ICloudTier, defaults: UserDefaults) {
        let price = priceTier(for: fits, defaults: defaults)
        defaults.set(fits.analyticsName, forKey: seenPlanKey)
        defaults.set(price.analyticsName, forKey: planKey)
        defaults.set(true, forKey: shownKey)
    }

    static func reset(_ defaults: UserDefaults) {
        [planKey, shownKey, seenPlanKey].forEach(defaults.removeObject(forKey:))
    }
}
