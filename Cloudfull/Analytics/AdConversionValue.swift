//
//  AdConversionValue.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import StoreKit
import os

// Apple's ad measurement keeps ONE conversion value per install. Meta's SDK writes it when it
// starts. Where no Meta SDK runs (the off regions, an unknown storefront, a build with no Meta
// key), the app writes it. This file holds that writer. It makes no network request: iOS sends
// the grouped report to the ad network later.
// The app stores every fact, also when Meta writes, so a launch where the app writes never
// writes a lower value than the stored set. Known limit: Meta's SDK writes fine 0 one time on its
// first run (FBSDKAppEvents.m:1104-1111); that write cannot be undone from here.
// A second limit: when a later launch has Meta's SDK as the writer (for example an off-region launch,
// where the app wrote, followed by an allowed-region launch), Meta writes from its own event history
// and can write a lower value than the app wrote. The app cannot prevent that.
// Apple's page for `updatePostbackConversionValue` says that for SKAdNetwork 4 and later any valid value may
// be written each time, and that the value does not need to rise with each call. So a lower value is
// accepted; this limit is real. Apple's AdAttributionKit pages do not state the rule.

/// Apple's three coarse values.
enum AdCoarseValue: Int, Sendable {
    case low = 0, medium, high
}

/// A fine value (0...63, counted in the first window only) and a coarse value (all windows).
struct AdConversionValue: Equatable, Sendable {
    var fine: Int
    var coarse: AdCoarseValue
}

/// The facts the app records, one bit each. `subscribed` also records the first payment after a free
/// trial. The stored set is the OR of the recorded bits; the fine
/// value is NOT the sum (see `AdConversionSchema`). `subscribed` = 1 and `lifetimePurchased` = 2 are
/// the bits the first build stored in `ads.conversionFacts`; the funnel bits and `trialStarted` are new.
struct AdFacts: OptionSet, Sendable {
    let rawValue: Int
    static let subscribed = AdFacts(rawValue: 1)               // bit 0: a monthly plan was bought (verified)
    static let lifetimePurchased = AdFacts(rawValue: 2)        // bit 1: the lifetime unlock was bought (verified)
    static let paywallShown = AdFacts(rawValue: 4)             // bit 2: the purchase screen was shown
    static let monthlyCheckoutStarted = AdFacts(rawValue: 8)   // bit 3: a monthly purchase was started
    static let lifetimeCheckoutStarted = AdFacts(rawValue: 16) // bit 4: a lifetime purchase was started
    static let trialStarted = AdFacts(rawValue: 32)            // bit 5: a free trial was started
    /// The six known bits. A higher bit in the stored number is ignored.
    static let knownMask = 63
}

/// The ONE table, and the one description of it. The fine value is the HIGHEST single step that
/// happened, never a sum: Meta reports only the highest-priority event in a conversion window, so one
/// fine value stands for one event. The numbers are the priority numbers to enter in Meta Events
/// Manager (1 lowest, 63 highest; the field accepts any number, with gaps), and the same table goes
/// into TikTok Events Manager and Google Ads, with the product's price as the money value of the two
/// purchase rows:
///
///    0 = installed, nothing more
///   10 = the purchase screen was shown          (Meta View content)
///   20 = a monthly purchase was started         (Meta SubscriptionInitiatedCheckout, custom)
///   30 = a lifetime purchase was started        (Meta Initiate checkout)
///   35 = a free trial was started               (Meta Start trial)
///   40 = the monthly plan was bought, or the first payment after a free trial was made (Meta Subscribe)
///   50 = the lifetime unlock was bought         (Meta Purchase)
///
/// The numbers have gaps on purpose: changing a fine value later pauses the running Meta and TikTok
/// app ads for 72 hours, so a new step (a free trial, a new product) must fit into a free number
/// without moving an old one. A started monthly and a started lifetime purchase have two numbers
/// because Meta gets two event names for them (`AdEventMap.meta`), and Meta's table maps one number to
/// one event. Bought beats started, and lifetime beats monthly. No other number is ever written.
/// Coarse value (it carries the plan in the later windows): high = the lifetime unlock was bought;
/// medium = the monthly plan was bought (a real payment) and no lifetime; low = everything else, also
/// every funnel step and a trial start.
enum AdConversionSchema {
    /// The fact an event records. Every event kind records one.
    static func fact(for event: AdEvent) -> AdFacts {
        switch event {
        case .paywallShown: return .paywallShown
        case .checkoutStarted(let purchase):
            return purchase.kind == .monthly ? .monthlyCheckoutStarted : .lifetimeCheckoutStarted
        case .trialStarted: return .trialStarted
        case .subscribed: return .subscribed
        case .lifetimePurchased: return .lifetimePurchased
        // `Paid` always follows `Subscribe` (40) or `Purchase` (50): it adds no step to the table.
        case .paid(let purchase): return purchase.kind == .monthly ? .subscribed : .lifetimePurchased
        case .tutorialCompleted: return []
        // A library tier, a plan tier, the two bin events and "notifications allowed" are audience signals, never conversion steps: the schema
        // stays as it is (a change of the table would pause running ads).
        case .libraryTier, .planTier, .photosAllowed, .firstItemInBin, .firstEmptyBin, .notificationsAllowed: return []
        }
    }

    static func value(for facts: AdFacts) -> AdConversionValue {
        let coarse: AdCoarseValue
        if facts.contains(.lifetimePurchased) {
            coarse = .high
        } else if facts.contains(.subscribed) {
            coarse = .medium
        } else {
            coarse = .low
        }
        let fine: Int
        if facts.contains(.lifetimePurchased) {
            fine = 50
        } else if facts.contains(.subscribed) {
            fine = 40
        } else if facts.contains(.trialStarted) {
            fine = 35
        } else if facts.contains(.lifetimeCheckoutStarted) {
            fine = 30
        } else if facts.contains(.monthlyCheckoutStarted) {
            fine = 20
        } else if facts.contains(.paywallShown) {
            fine = 10
        } else {
            fine = 0
        }
        return AdConversionValue(fine: fine, coarse: coarse)
    }
}

/// The one call to Apple. The live type calls StoreKit; tests use a fake.
/// The app never locks the window: Meta's guidance is "Don't use lock windows. To avoid
/// under-reporting and suboptimal performance, don't use lock windows in your app setup", and Events
/// Manager does not support them (Meta business help 332131285040809). `lockWindow` stays in the
/// protocol only so a test can prove that no call passes true.
protocol AdConversionUpdating {
    func update(_ value: AdConversionValue, lockWindow: Bool)
}

/// A failed call has no retry and no user-visible effect. iOS ignores the call when no postback is
/// pending. In a Debug build started with `-cloudfull-ads-debug`, each call and its result go to
/// the log, so a real-key test can see what Apple answered (`debugLog` is false in Release).
struct LiveConversionUpdater: AdConversionUpdating {
    var debugLog = false

    func update(_ value: AdConversionValue, lockWindow: Bool) {
        let coarse: SKAdNetwork.CoarseConversionValue
        switch value.coarse {
        case .low: coarse = .low
        case .medium: coarse = .medium
        case .high: coarse = .high
        }
        #if DEBUG
        let log = debugLog
        #endif
        SKAdNetwork.updatePostbackConversionValue(value.fine, coarseValue: coarse, lockWindow: lockWindow) { error in
            #if DEBUG
            if log {
                Logger(subsystem: "com.cloudfull.app", category: "AdConversion").info(
                    "postback update fine=\(value.fine) coarse=\(String(describing: value.coarse), privacy: .public) lock=\(lockWindow) error=\(error?.localizedDescription ?? "none", privacy: .public)")
            }
            #endif
        }
    }
}

/// Holds the set of recorded facts and makes the update calls. The set only grows, so the value
/// never goes down.
@MainActor
struct AdConversionWriter {
    static let factsKey = "ads.conversionFacts"

    let defaults: UserDefaults
    let updater: any AdConversionUpdating

    /// Pure. The app writes when production conditions hold (`result.appleAdsMayRun`, the same
    /// conditions that let Apple Ads attribution run) and the Meta sink does not start in this
    /// launch. Meta starts when the gate opens the SDKs and the build carries Meta keys.
    nonisolated static func appIsWriter(_ result: AdGateResult, keys: AdKeys) -> Bool {
        result.appleAdsMayRun && !(result.sdksMayStart && keys.hasMeta)
    }

    /// The facts recorded so far. Only the six known bits are read.
    var stored: AdFacts {
        AdFacts(rawValue: defaults.integer(forKey: Self.factsKey) & AdFacts.knownMask)
    }

    /// At the launch decision. Registers the install (0, low on the first launch) and carries
    /// the stored value into the later windows.
    func register() {
        updater.update(AdConversionSchema.value(for: stored), lockWindow: false)
    }

    /// After the facade accepted the event (purchases passed the send rules). A fact that is
    /// already recorded makes no call. `writeToApple` false (Meta's SDK is the writer in this
    /// launch) only stores the fact, so a later launch where the app writes never lowers the value.
    func record(_ event: AdEvent, writeToApple: Bool = true) {
        let fact = AdConversionSchema.fact(for: event)
        let facts = stored
        guard !facts.contains(fact) else { return }
        let all = facts.union(fact)
        defaults.set(all.rawValue, forKey: Self.factsKey)
        guard writeToApple else { return }
        updater.update(AdConversionSchema.value(for: all), lockWindow: false)
    }
}
