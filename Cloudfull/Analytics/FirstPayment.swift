//
//  FirstPayment.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// The first-payment marker. It records the one transaction that is this install's first real
/// payment (Monthly or Lifetime, never a free trial). Two readers use it:
/// - the usage keys `firstPaid.*` (K25 to K27) and the install fact `daysToFirst.paid` (F5);
/// - the ad facade, which sends the custom ad event `Paid` only for the transaction the marker holds.
///
/// It ignores the ad gate, the region and the 24 hour rule: it is a fact about this install, not an
/// ad send. A person who paid before this build (the seed) holds `preUpdate`, so `Paid` never
/// fires for that person.
@MainActor
final class FirstPayment {
    static let shared = FirstPayment(defaults: .standard, record: .live)

    /// String: the first payment's transaction id in decimal, or `preUpdate`.
    static let markerKey = "usage.firstPayment"
    /// Int: whole days from install to the first payment.
    static let dayKey = "usage.firstPaymentDay"
    /// Bool: the seed rule ran once at a settled access.
    static let seedCheckedKey = "usage.firstPaymentSeedChecked"
    /// String: the onboarding flow version of this install (`1`, `1.5` or `2`). Decided once by the
    /// onboarding store; read here to tell an install from before the update from a new one.
    static let flowVersionKey = "onboarding.flowVersion"
    static let preUpdate = "preUpdate"
    /// [String] of `<originalID>=<paywall source>`: where a local Monthly purchase started a free trial,
    /// so the trial's first paid renewal credits that source (K26). Newest last, at most
    /// `AdEvents.trialIDsCap` entries, like the facade's trial id list.
    static let trialSourcesKey = "usage.firstPaymentTrialSources"
    /// [String] of `<originalID>=<trial end, seconds since 1970>`: the free trials this install started,
    /// whatever the ad gate said. The marker's own list: the ad facade's trial lists are never read or
    /// written here, so the existing ad events stay as they were. Newest last, at most
    /// `AdEvents.trialIDsCap` entries.
    static let trialEndsKey = "usage.firstPaymentTrialEnds"

    /// Where the counts and the install fact go. Tests pass a recorder; the app uses `Usage`.
    struct Record {
        var count: @MainActor (String) -> Void
        var installFact: @MainActor (String, String) -> Void
        /// Whole days from install to the given date (the payment's purchase date), never below 0.
        var day: @MainActor (Date) -> Int
        /// The clock for the 35-day rule of a trial's first paid renewal.
        var now: @MainActor () -> Date = { Date() }

        @MainActor static let live = Record(
            count: { Usage.shared.firstPaymentCount($0) },
            installFact: { Usage.shared.setInstallFact($0, $1) },
            day: { Usage.shared.daysSinceInstall(to: $0) }
        )
    }

    private let defaults: UserDefaults
    private let record: Record

    init(defaults: UserDefaults, record: Record) {
        self.defaults = defaults
        self.record = record
    }

    /// The marker, or nil while this install has no first payment.
    var marker: String? { defaults.string(forKey: Self.markerKey) }

    /// Call BEFORE the matching `AdEvents.purchased` / `considerFirstPaid`, at every place a payment is
    /// first seen. Sets the marker only when ALL hold: the marker is empty; the transaction is not
    /// revoked; the person bought it (not Family Sharing); it was not replaced by an upgrade; it is not
    /// a free trial; it came from this install (a direct purchase, or its `appAccountToken` is this
    /// install's token); and either the reason is a purchase, or it is a monthly renewal of a free trial
    /// this install started (`trialEndsKey`), seen no later than 35 days after that trial ended. The
    /// empty marker makes it the first paid renewal. This rule reads none of the ad facade's lists.
    ///
    /// A renewal also waits for the seed: until `seedIfNeeded` has run (or the install is a new one,
    /// flow `2`), a renewal never sets the marker. An install from before this build may carry a
    /// renewal of a plan bought on an old build; the seed decides that person (`preUpdate`).
    func note<T: AdTransactionFacts>(_ transaction: T, kind: Usage.PurchaseProduct, tier: String?,
                                     source: Entitlements.PaywallSource?, localPurchase: Bool,
                                     installToken: UUID?) {
        if transaction.offerIsFreeTrial {
            if kind == .monthly, transaction.reason == .purchase, transaction.revocationDate == nil,
               transaction.ownershipType == .purchased,
               localPurchase || (installToken != nil && transaction.appAccountToken == installToken) {
                saveTrialEnd(transaction)
                if localPurchase, let source { saveTrialSource(source, for: transaction.originalID) }
            }
            return
        }
        guard marker == nil,
              transaction.revocationDate == nil,
              transaction.ownershipType == .purchased,
              !transaction.isUpgraded,
              !transaction.offerIsFreeTrial,
              localPurchase || (installToken != nil && transaction.appAccountToken == installToken)
        else { return }
        if transaction.reason == .renewal {
            guard !Self.renewalWaitsForSeed(defaults: defaults), kind == .monthly,
                  let end = trialEnd(of: transaction.originalID),
                  record.now() <= end.addingTimeInterval(AdEvents.firstPaidFreshness)
            else { return }
        } else if transaction.reason != .purchase {
            return
        }
        // The day of the payment itself, not the day the app sees it: a renewal charged while the app
        // was closed arrives later.
        let day = record.day(transaction.purchaseDate)
        defaults.set(String(transaction.id), forKey: Self.markerKey)
        defaults.set(day, forKey: Self.dayKey)
        let product = kind.rawValue
        // A trial's first paid renewal has no paywall up: credit the paywall where the trial started.
        let credited = source?.rawValue ?? trialSource(for: transaction.originalID)
        record.count("firstPaid.\(product)")
        if let tier { record.count("firstPaid.\(product).\(tier)") }
        record.count("firstPaid.\(product).from.\(credited ?? "none")")
        record.installFact("daysToFirst.paid", String(day))
    }

    /// True while a renewal must wait for the marker: the seed has not run yet and the install is not a
    /// new one (flow `2`). The ad facade reads it only to leave `ads.paid.*` uncounted until then; its
    /// existing events never wait.
    static func renewalWaitsForSeed(defaults: UserDefaults) -> Bool {
        !defaults.bool(forKey: seedCheckedKey) && defaults.string(forKey: flowVersionKey) != "2"
    }

    private func saveTrialEnd<T: AdTransactionFacts>(_ trial: T) {
        let prefix = "\(trial.originalID)="
        let end = trial.expirationDate ?? trial.purchaseDate.addingTimeInterval(AdEvents.trialLengthFallback)
        var entries = (defaults.stringArray(forKey: Self.trialEndsKey) ?? []).filter { !$0.hasPrefix(prefix) }
        entries.append(prefix + String(end.timeIntervalSince1970))
        if entries.count > AdEvents.trialIDsCap { entries.removeFirst(entries.count - AdEvents.trialIDsCap) }
        defaults.set(entries, forKey: Self.trialEndsKey)
    }

    private func trialEnd(of originalID: UInt64) -> Date? {
        let prefix = "\(originalID)="
        return (defaults.stringArray(forKey: Self.trialEndsKey) ?? [])
            .last { $0.hasPrefix(prefix) }
            .flatMap { Double($0.dropFirst(prefix.count)) }
            .map { Date(timeIntervalSince1970: $0) }
    }

    private func saveTrialSource(_ source: Entitlements.PaywallSource, for originalID: UInt64) {
        let prefix = "\(originalID)="
        var entries = (defaults.stringArray(forKey: Self.trialSourcesKey) ?? []).filter { !$0.hasPrefix(prefix) }
        entries.append(prefix + source.rawValue)
        if entries.count > AdEvents.trialIDsCap { entries.removeFirst(entries.count - AdEvents.trialIDsCap) }
        defaults.set(entries, forKey: Self.trialSourcesKey)
    }

    private func trialSource(for originalID: UInt64) -> String? {
        let prefix = "\(originalID)="
        return (defaults.stringArray(forKey: Self.trialSourcesKey) ?? [])
            .last { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
    }

    /// Call when access changes. Runs once, at the first settled access of this build, and only for an
    /// install that began on the old flow (`1` or `1.5`). A person who already paid (Lifetime, the
    /// early paid-app buyer, or a paid Monthly that is not a trial) gets `preUpdate`, so the later
    /// `Paid` event never fires for them. A new install (`2`) is never seeded, so its own trial cannot
    /// block its later first payment.
    func seedIfNeeded(access: Access) {
        guard !defaults.bool(forKey: Self.seedCheckedKey) else { return }
        if case .unknown = access { return }
        guard let version = defaults.string(forKey: Self.flowVersionKey) else { return }   // not decided yet
        defer { defaults.set(true, forKey: Self.seedCheckedKey) }
        guard version == "1" || version == "1.5", marker == nil else { return }
        let paid: Bool
        switch access {
        case .lifetime, .legacy: paid = true
        case .monthly(_, let isTrial, _, _): paid = !isTrial
        default: paid = false
        }
        guard paid else { return }
        defaults.set(Self.preUpdate, forKey: Self.markerKey)
        record.count("firstPaid.seededAtUpdate")
    }

    /// DEBUG launch argument `-cloudfull-reset-first-paid`: forget the marker, its day, the seed check
    /// and the facade's note of which `Paid` outcomes were already counted for the marker.
    static func debugReset(defaults: UserDefaults) {
        for key in [markerKey, dayKey, seedCheckedKey, trialSourcesKey, trialEndsKey, AdEvents.paidNotedKey] { defaults.removeObject(forKey: key) }
    }
}
