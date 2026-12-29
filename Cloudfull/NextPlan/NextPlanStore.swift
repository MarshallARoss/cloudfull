//
//  NextPlanStore.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import StoreKit

/// The estimated library, for the bin card and the screen after Empty Bin. The numbers live in memory only: a
/// person's library size never goes to disk. Only the names of the plans already shown on screen 6 are saved.
@MainActor
final class NextPlanStore: ObservableObject {
    static let shared = NextPlanStore()

    /// The tier names that already showed "You did it!" (`50GB`, `200GB`, `2TB`, `6TB`). Nothing else is saved.
    static let reachedKey = "nextPlan.reached"
    /// The plan the person walks to: the tier NAME only, never a size. Written when the target is known, cleared when
    /// the plan is reached. It keeps the crossing: 51 GB, clear 2, clear 2 ends in "You did it!".
    static let aimKey = "nextPlan.aim"
    /// One estimate is kept this long in memory (1 hour), minus what was emptied.
    static let keepSeconds: TimeInterval = 3_600

    /// S: the estimated library now, in bytes. Includes the bin until it is emptied. Nil: not ready, limited access, or
    /// the estimate failed.
    @Published private(set) var estimate: Int64?
    private var estimateDate: Date?

    private let defaults: UserDefaults
    private let estimator: () async -> Int64?
    private let isFullAccess: @MainActor () -> Bool
    private let now: () -> Date
    private var running: Task<Void, Never>?
    /// What Empty Bin freed while the estimate still ran. The answer counts those bytes (it started before the empty),
    /// so the library now is the answer minus them, and the plan the person crossed is known from the answer.
    private var freedWhileRunning: Int64 = 0

    init(defaults: UserDefaults = .standard,
         estimator: (() async -> Int64?)? = nil,
         isFullAccess: @escaping @MainActor () -> Bool = { PhotoLibraryService.shared.authStatus == .authorized },
         now: @escaping () -> Date = { Date() }) {
        self.defaults = defaults
        self.isFullAccess = isFullAccess
        self.now = now
        self.estimator = estimator ?? {
            #if DEBUG
            if let gigabytes = OnboardingFlowLaunch.savingsGigabytes { return Int64(gigabytes * 1e9) }
            #endif
            return await LibrarySizeEstimator.run().estimate?.bytes
        }
    }

    // MARK: The estimate

    /// Starts the estimate when the bin opens. It runs in the background (the estimator is a utility task, off the main
    /// thread) and the screen never waits for it. An estimate under an hour old stays, so a new bin open does not make
    /// a new one. A start while one runs does nothing.
    func startEstimate() {
        guard isFullAccess() else {
            estimate = nil
            estimateDate = nil
            return
        }
        if estimate != nil, let date = estimateDate, now().timeIntervalSince(date) < Self.keepSeconds { return }
        guard running == nil else { return }
        if estimate != nil { estimate = nil; estimateDate = nil }   // older than an hour
        freedWhileRunning = 0
        running = Task { [weak self, estimator] in
            let bytes = await estimator()
            guard let self else { return }
            self.running = nil
            let freed = self.freedWhileRunning
            self.freedWhileRunning = 0
            guard let bytes else { return }
            if freed > 0 {
                // An empty happened while the estimate ran: the answer is S + C of that empty. Keep the crossing.
                if let tier = NextPlanMath.target(below: Double(bytes) / NextPlanMath.gb) { self.saveAimIfLarger(tier) }
                self.estimate = max(bytes - freed, 0)
            } else {
                self.estimate = bytes
            }
            self.estimateDate = self.now()
        }
    }

    /// An Empty Bin freed `bytes`. The library is the estimate minus them. The estimate is NOT made again on that screen.
    func binWasEmptied(freed bytes: Int64) {
        if let estimate { self.estimate = max(estimate - bytes, 0) }
        if running != nil { freedWhileRunning += max(bytes, 0) }
    }

    #if DEBUG
    func debugSetEstimate(_ bytes: Int64?) { estimate = bytes; estimateDate = bytes == nil ? nil : now() }
    #endif

    // MARK: Screens

    var reachedTiers: Set<String> {
        Set(defaults.stringArray(forKey: Self.reachedKey) ?? [])
    }

    /// The plan the person walks to, or nil.
    var aim: ICloudTier? {
        guard let name = defaults.string(forKey: Self.aimKey) else { return nil }
        return NextPlanMath.tiers.first { $0.analyticsName == name }
    }

    /// A late answer must not replace a larger live aim.
    func saveAimIfLarger(_ tier: ICloudTier) {
        if let live = aim, !reachedTiers.contains(live.analyticsName), live.capacity >= tier.capacity { return }
        saveAim(tier)
    }

    private func saveAim(_ tier: ICloudTier) { defaults.set(tier.analyticsName, forKey: Self.aimKey) }

    /// The plan was reached and shown: the name is saved (once per plan) and the aim is cleared.
    func markReached(_ tier: ICloudTier) {
        var names = reachedTiers
        names.insert(tier.analyticsName)
        defaults.set(names.sorted(), forKey: Self.reachedKey)
        if let aim, aim.capacity <= tier.capacity { defaults.removeObject(forKey: Self.aimKey) }
    }

    /// The screen to show after an Empty Bin that freed `clearedNow`. `reclaimedTotal` already includes it. The plan
    /// that the screen aims at is remembered, until it is reached.
    func screen(clearedNow: Int64, reclaimedTotal: Int64) -> NextPlanScreen {
        let result = NextPlanMath.resolve(librarySize: estimate, clearedTotal: reclaimedTotal, clearedNow: clearedNow,
                                          reachedBefore: reachedTiers, aim: aim)
        if case .reached = result.screen {} else if let target = result.target { saveAim(target) }
        return result.screen
    }

    /// The bin card, or nil.
    func card(reclaimedTotal: Int64, pendingBytes: Int64) -> NextPlanMath.BinCard? {
        let live = aim.flatMap { reachedTiers.contains($0.analyticsName) ? nil : $0 }
        return NextPlanMath.binCard(librarySize: estimate, clearedTotal: reclaimedTotal, pendingBytes: pendingBytes, aim: live)
    }

    // MARK: Prices (screen 6)

    /// The yearly saving of a reached plan in the storefront's money, or nil when the country has no price.
    func savingText(tier: ICloudTier, fitsBefore: ICloudTier) async -> String? {
        var code: String?
        #if DEBUG
        code = OnboardingFlowLaunch.savingsStorefront
        #endif
        if code == nil { code = await Storefront.current?.countryCode }
        let table = ICloudPriceTable.shared
        // A damaged price file leaves only the US prices: show them to a US storefront only.
        if table.readOn.isEmpty, code?.uppercased() != "USA" { return nil }
        let row = table.entry(forStorefront: code, productCurrency: Self.currentProductCurrency())
        guard let saving = NextPlanMath.yearlySaving(from: fitsBefore, to: tier, prices: row.entry) else { return nil }
        let style: Decimal.FormatStyle.Currency = .currency(code: row.entry.currency)
            .precision(.fractionLength(saving.digits))
            .locale(.current)
        return saving.amount.formatted(style)
    }

    private static func currentProductCurrency() -> String? {
        let products = Entitlements.shared.products
        let monthly = products.first(where: { $0.id == Entitlements.shared.offeredMonthlyID })
            ?? products.first(where: { StoreProducts.isMonthly($0.id) })
        return monthly?.priceFormatStyle.currencyCode
    }
}
