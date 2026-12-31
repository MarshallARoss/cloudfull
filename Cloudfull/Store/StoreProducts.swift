//
//  StoreProducts.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// The two in-app unlock products, and the fixed facts `AccessResolver`
/// needs about them. Holds no StoreKit type, so `Access.swift` can resolve
/// access with no StoreKit import.
enum StoreProducts {
    // Product IDs follow `com.cloudfull.app.unlock.<plan>.<US price in
    // cents>`. A product never changes its price. A new price is a new
    // product with a new ID, for example `com.cloudfull.app.unlock.monthly.399`.

    /// Every monthly product ID starts with this prefix.
    static let monthlyPrefix = "com.cloudfull.app.unlock.monthly."
    /// Every lifetime product ID starts with this prefix.
    static let lifetimePrefix = "com.cloudfull.app.unlock.lifetime."

    /// The monthly plan the paywall OFFERS (1.3.4): $1.00 a month, with a 7-day free trial introductory offer,
    /// in the subscription group "Cloudfull Unlock". (`monthly.100` was created first but could not go to review, so
    /// the offered product is its replacement `monthly.100b`; both price tiers read `100`.)
    static let monthly = "com.cloudfull.app.unlock.monthly.100b"
    /// The lifetime unlock the paywall and Settings OFFER (1.3.4): $10.00, non-consumable (`lifetime.1000b`).
    static let lifetime = "com.cloudfull.app.unlock.lifetime.1000b"
    /// The one-time prices of the savings path (1.3.15): one month of the person's Apple plan, paid once. The 2 TB
    /// price is `legacyLifetime` (`lifetime.999`); these two are the 6 TB and 12 TB ones.
    static let lifetime2999 = "com.cloudfull.app.unlock.lifetime.2999"
    static let lifetime5999 = "com.cloudfull.app.unlock.lifetime.5999"

    /// The one-time product of the price screen for a saved plan word (`2TB`, `6TB`, `12TB`; nil: none saved).
    static func oneTimeID(forPlan word: String?) -> String {
        switch word {
        case "6TB": return lifetime2999
        case "12TB": return lifetime5999
        default: return legacyLifetime
        }
    }

    /// The first replacement-era products, offered only when the `b` ones did not load.
    static let previousMonthly = "com.cloudfull.app.unlock.monthly.100"
    static let previousLifetime = "com.cloudfull.app.unlock.lifetime.1000"
    /// The earlier plans, recognized forever: a person who has one keeps access. `legacyLifetime` is offered again from
    /// 1.3.15 (the one-time price of the price screen). The
    /// resolver, the payment history, Family Sharing, restore and analytics treat any `unlock.monthly.*` as
    /// monthly and any `unlock.lifetime.*` as lifetime (by prefix).
    static let legacyMonthly = "com.cloudfull.app.unlock.monthly.299"
    static let legacyLifetime = "com.cloudfull.app.unlock.lifetime.999"
    /// The order the paywall tries when a product did not load: the offered one, the first replacement, the earliest.
    static let monthlyFallbackChain = [monthly, previousMonthly, legacyMonthly]
    static let lifetimeFallbackChain = [lifetime, previousLifetime, legacyLifetime]
    /// Every unlock product the app loads and matches.
    static let unlockIDs: Set<String> = Set(monthlyFallbackChain + lifetimeFallbackChain + [lifetime2999, lifetime5999])
    /// The product ID of a monthly plan (any price), by prefix.
    static func isMonthly(_ productID: String) -> Bool { productID.hasPrefix(monthlyPrefix) }
    /// The product ID of a lifetime unlock (any price), by prefix.
    static func isLifetime(_ productID: String) -> Bool { productID.hasPrefix(lifetimePrefix) }

    /// Any unlock product, current or future, by prefix. Transaction filters use this and not `unlockIDs`, so a
    /// product added later (a price test) never locks out a person who bought it on an older build.
    static func isUnlockProduct(_ productID: String) -> Bool { isMonthly(productID) || isLifetime(productID) }

    /// The price tier of an unlock product: the last dot-separated part of
    /// its ID, for example `com.cloudfull.app.unlock.monthly.299` → `299`.
    /// `nil` for anything else, including the old tier-less
    /// `com.cloudfull.app.unlock.monthly`, a tip ID, or an empty or
    /// non-numeric tail.
    static func tier(of productID: String) -> String? {
        let tail: Substring
        if productID.hasPrefix(monthlyPrefix) {
            tail = productID.dropFirst(monthlyPrefix.count)
        } else if productID.hasPrefix(lifetimePrefix) {
            tail = productID.dropFirst(lifetimePrefix.count)
        } else {
            return nil
        }
        // The price in cents, then optional lowercase letters (`100b`, a replacement product with the same price).
        let digits = tail.prefix { $0 >= "0" && $0 <= "9" }
        let letters = tail.dropFirst(digits.count)
        guard !digits.isEmpty, letters.allSatisfy({ $0 >= "a" && $0 <= "z" }) else { return nil }
        return String(digits)
    }

    // No hard-coded subscription group id here. The local
    // `Cloudfull.storekit` file used by Xcode's test configuration is not
    // synced with App Store Connect, so its group id does not match the
    // real one. Read `product.subscription?.subscriptionGroupID` from the
    // loaded monthly product at runtime instead. See
    // `Entitlements.subscriptionGroupID`.

    /// Every build that was ever live as a paid download. ASC verified
    /// 2026-11-03: build 17 (version 1.0) was the only paid build.
    static let paidBuilds: Set<String> = ["17"]

    /// The day the App Store price became Free. The second legacy
    /// signal: an original purchase dated before this day was a paid
    /// download, even if `paidBuilds` does not name its exact build.
    ///
    /// Set to the day of the 1.1 TestFlight upload (2026-11-04): every
    /// original purchase before it was a $6.99 download, since the price
    /// cannot become Free before this build exists. A later date would
    /// count free downloads made after the price change as legacy, so it gives
    /// away MORE free unlocks; an earlier one would miss paid buyers.
    /// (A far-future value would make every install legacy; `.distantPast`
    /// turns the signal off.)
    static let freeSinceDate: Date = ISO8601DateFormatter().date(from: "2026-11-04T00:00:00Z") ?? .distantPast

    /// False for an open-source fork built under a different bundle id. A
    /// fork never shows the paywall.
    static let isOfficialBuild = Bundle.main.bundleIdentifier == "com.cloudfull.app"
}
