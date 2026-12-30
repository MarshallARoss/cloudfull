//
//  FirstPayment.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import StoreKit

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
    static let shared = FirstPayment(defaults: .standard, record: .live, history: FirstPayment.livePaidHistory)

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
    /// String `<id>|<day>|<product>|<tier>|<source>`: a purchase made on an old install (flow `1` or
    /// `1.5`) before the seed decided. The seed turns it into the marker (no earlier payment) or drops
    /// it (`preUpdate`), so a person who paid before the update is never marked first.
    static let pendingKey = "usage.firstPaymentPending"

    /// Where the counts and the install fact go. Tests pass a recorder; the app uses `Usage`.
    struct Record {
        var count: @MainActor (String) -> Void
        var installFact: @MainActor (String, String) -> Void
        /// Whole days from install to the given date (the payment's purchase date), never below 0.
        var day: @MainActor (Date) -> Int

        @MainActor static let live = Record(
            count: { Usage.shared.firstPaymentCount($0) },
            installFact: { Usage.shared.setInstallFact($0, $1) },
            day: { Usage.shared.daysSinceInstall(to: $0) }
        )
    }

    /// Reads the StoreKit history: the ids of the paid unlock transactions bought before the given date.
    typealias PaidHistory = @MainActor (Date) async -> [UInt64]

    private let defaults: UserDefaults
    private let record: Record
    /// nil (tests): the seed takes "no paid history" at once, with no read.
    private let history: PaidHistory?
    /// The history's answer for this process, once read.
    private var paidHistory: [UInt64]?
    /// The one history read of this process; tests await it.
    private(set) var historyRead: Task<Void, Never>?
    /// The latest settled access, for the seed that runs when the history read ends.
    private var latestAccess: Access = .unknown

    init(defaults: UserDefaults, record: Record, history: PaidHistory? = nil) {
        self.defaults = defaults
        self.record = record
        self.history = history
    }

    /// The marker, or nil while this install has no first payment.
    var marker: String? { defaults.string(forKey: Self.markerKey) }

    /// Call BEFORE the matching `AdEvents.purchased` / `considerFirstPaid`, at every place a payment is
    /// first seen. Sets the marker only when ALL hold: the marker is empty; the transaction is not
    /// revoked; the person bought it (not Family Sharing); it was not replaced by an upgrade; it is not
    /// a free trial; it came from this install (a direct purchase, or its `appAccountToken` is this
    /// install's token); and either the reason is a purchase, or it is a monthly renewal of a free trial
    /// this install started (`trialEndsKey`). The empty marker makes it the first paid renewal. The
    /// marker ignores the ad code's time rules (the facade counts a late one as `missed.otherSkip`).
    ///
    /// On an old install (flow `1` or `1.5`) a purchase made before the seed decided is held
    /// (`pendingKey`); the seed then sets the marker from it or drops it.
    ///
    /// A renewal also waits for the seed: until `seedIfNeeded` has run (or the install is a new one,
    /// flow `2`), a renewal never sets the marker. An install from before this build may carry a
    /// renewal of a plan bought on an old build; the seed decides that person (`preUpdate`).
    ///
    /// `startsCodeMonth`: a free month from an offer code that starts the plan on this install. Apple can
    /// write it as a renewal (after the free week), so the reason is not read for it.
    func note<T: AdTransactionFacts>(_ transaction: T, kind: Usage.PurchaseProduct, tier: String?,
                                     source: Entitlements.PaywallSource?, localPurchase: Bool,
                                     installToken: UUID?, startsCodeMonth: Bool = false) {
        if transaction.offerIsFreeTrial {
            if kind == .monthly, transaction.reason == .purchase || startsCodeMonth, transaction.revocationDate == nil,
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
                  trialEnd(of: transaction.originalID) != nil
            else { return }
        } else if transaction.reason != .purchase {
            return
        }
        // The day of the payment itself, not the day the app sees it: a renewal charged while the app
        // was closed arrives later.
        let day = record.day(transaction.purchaseDate)
        // A trial's first paid renewal has no paywall up: credit the paywall where the trial started.
        let credited = source?.rawValue ?? trialSource(for: transaction.originalID)
        if transaction.reason == .purchase, isOldInstall, !defaults.bool(forKey: Self.seedCheckedKey) {
            if defaults.string(forKey: Self.pendingKey) == nil {
                defaults.set([String(transaction.id), String(day), kind.rawValue, tier ?? "", credited ?? ""]
                    .joined(separator: "|"), forKey: Self.pendingKey)
            }
            return
        }
        setMarker(id: String(transaction.id), day: day, product: kind.rawValue, tier: tier, source: credited)
    }

    private func setMarker(id: String, day: Int, product: String, tier: String?, source: String?) {
        defaults.set(id, forKey: Self.markerKey)
        defaults.set(day, forKey: Self.dayKey)
        record.count("firstPaid.\(product)")
        if let tier { record.count("firstPaid.\(product).\(tier)") }
        record.count("firstPaid.\(product).from.\(source ?? "none")")
        record.installFact("daysToFirst.paid", String(day))
    }

    private var isOldInstall: Bool {
        let version = defaults.string(forKey: Self.flowVersionKey)
        return version == "1" || version == "1.5"
    }

    /// True when `id` is the purchase held for the seed (the ad facade leaves `ads.paid.*` uncounted).
    static func isPending(_ id: UInt64, defaults: UserDefaults) -> Bool {
        defaults.string(forKey: pendingKey)?.split(separator: "|").first.map(String.init) == String(id)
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

    /// True when this install started a free trial of this plan.
    func knowsTrial(originalID: UInt64) -> Bool { trialEnd(of: originalID) != nil }

    /// A free month on a plan whose trial this install started: the first payment now follows the end of
    /// that month. Changes the date of an entry that exists, to a later one only. Never adds an entry.
    func extendTrialEnd(originalID: UInt64, to end: Date) {
        guard let current = trialEnd(of: originalID), end > current else { return }
        let prefix = "\(originalID)="
        let entries = (defaults.stringArray(forKey: Self.trialEndsKey) ?? []).map {
            $0.hasPrefix(prefix) ? prefix + String(end.timeIntervalSince1970) : $0
        }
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
    /// install that began on the old flow (`1` or `1.5`). A new install (`2`) is never seeded, so its own
    /// trial cannot block its later first payment.
    ///
    /// The live app first reads the StoreKit history once (`Transaction.all`, async, read-only; never on a
    /// flow `2` install, never blocking a caller). Until it ends the seed stays "not checked": renewals
    /// wait and a purchase is held (`pendingKey`). Then `seed(access:paidIDs:)` decides.
    func seedIfNeeded(access: Access) {
        if case .unknown = access {} else { latestAccess = access }
        guard let history, paidHistory == nil, !defaults.bool(forKey: Self.seedCheckedKey),
              access != .unknown, isOldInstall, marker == nil else {
            seed(access: access, paidIDs: paidHistory ?? [])
            return
        }
        guard historyRead == nil else { return }
        let cutoff = Date()
        historyRead = Task { @MainActor [weak self] in
            let ids = await history(cutoff)
            guard let self else { return }
            self.paidHistory = ids
            self.seed(access: self.latestAccess, paidIDs: ids)
        }
    }

    /// The seed rule. A person who already paid gets `preUpdate` and K27 once, so `Paid` never fires for
    /// them: a paid unlock in the StoreKit history (`paidIDs`, also a lapsed Monthly) other than the
    /// purchase held in `pendingKey`, the early paid-app buyer (`legacy`), or a current Lifetime or paid Monthly (unless that
    /// access comes from the purchase held in `pendingKey`). Otherwise a held purchase becomes the
    /// marker; its `Subscribe` or `Purchase` already went out without `Paid`, so `Paid` counts as missed.
    /// It also copies the trials the ad facade saved on the old build into the marker's own list
    /// (read-only on the facade's keys).
    func seed(access: Access, paidIDs: [UInt64]) {
        guard !defaults.bool(forKey: Self.seedCheckedKey) else { return }
        if case .unknown = access { return }
        guard defaults.string(forKey: Self.flowVersionKey) != nil else { return }   // not decided yet
        defer { defaults.set(true, forKey: Self.seedCheckedKey) }
        guard isOldInstall else { return }
        copyFacadeTrials()
        // Read when the history read has ENDED: a purchase can be held while it runs. The held purchase
        // is in the history too (the listener can see it before the first refresh), so it is excluded
        // by id, not by date.
        let pending = defaults.string(forKey: Self.pendingKey)?.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        defaults.removeObject(forKey: Self.pendingKey)
        let paidBefore = paidIDs.contains { String($0) != pending?.first }
        guard marker == nil else { return }
        let accessPaid: Bool
        switch access {
        case .lifetime: accessPaid = true
        case .monthly(_, let isTrial, _, _): accessPaid = !isTrial
        default: accessPaid = false
        }
        if case .legacy = access {} else if !paidBefore, !(accessPaid && pending == nil) {
            guard let pending, pending.count == 5, let day = Int(pending[1]) else { return }
            setMarker(id: pending[0], day: day, product: pending[2], tier: pending[3].isEmpty ? nil : pending[3],
                      source: pending[4].isEmpty ? nil : pending[4])
            var noted = defaults.stringArray(forKey: AdEvents.paidNotedKey) ?? []
            noted.append("\(pending[0]).otherSkip")
            defaults.set(noted, forKey: AdEvents.paidNotedKey)
            record.count("ads.paid.missed.otherSkip")
            return
        }
        defaults.set(Self.preUpdate, forKey: Self.markerKey)
        record.count("firstPaid.seededAtUpdate")
    }

    /// Read-only on the facade's `ads.trialOriginalIDs` and `ads.trialEndDates`.
    private func copyFacadeTrials() {
        let ids = defaults.stringArray(forKey: AdEvents.trialOriginalIDsKey) ?? []
        let ends = defaults.dictionary(forKey: AdEvents.trialEndDatesKey) as? [String: Double] ?? [:]
        var entries = defaults.stringArray(forKey: Self.trialEndsKey) ?? []
        for id in ids where !entries.contains(where: { $0.hasPrefix("\(id)=") }) {
            guard let end = ends[id] else { continue }
            entries.append("\(id)=\(end)")
        }
        if entries.count > AdEvents.trialIDsCap { entries.removeFirst(entries.count - AdEvents.trialIDsCap) }
        if !entries.isEmpty { defaults.set(entries, forKey: Self.trialEndsKey) }
    }

    /// The live history read: a verified, not revoked, bought (not Family Sharing), not free-trial
    /// transaction of an unlock product (any price tier, also the old tier-less ids). The date is only a
    /// second guard (bought before the read began); the seed excludes the held purchase by id.
    static let livePaidHistory: PaidHistory = { cutoff in
        var ids: [UInt64] = []
        for await result in Transaction.all {
            guard case .verified(let t) = result, t.productID.hasPrefix("com.cloudfull.app.unlock."),
                  t.revocationDate == nil, t.ownershipType == .purchased, !t.offerIsFreeTrial,
                  t.purchaseDate < cutoff else { continue }
            ids.append(t.id)
        }
        return ids
    }

    /// DEBUG launch argument `-cloudfull-reset-first-paid`: forget the marker, its day, the seed check
    /// and the facade's note of which `Paid` outcomes were already counted for the marker.
    static func debugReset(defaults: UserDefaults) {
        for key in [markerKey, dayKey, seedCheckedKey, trialSourcesKey, trialEndsKey, pendingKey, AdEvents.paidNotedKey] { defaults.removeObject(forKey: key) }
    }
}
