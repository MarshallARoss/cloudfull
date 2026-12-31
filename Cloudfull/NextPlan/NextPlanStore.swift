//
//  NextPlanStore.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import Photos
import StoreKit

/// The estimated library, for the bin card, the screen after Empty Bin and the savings screen: one shared run, so the
/// screens agree. The numbers live in memory only: a person's library size never goes to disk. Only the names of the plans already shown on screen 6 are saved.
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
    private let estimator: (LibraryEstimateProgress) async -> LibraryEstimateRun
    private let counter: () async -> (photos: Int, videos: Int)?
    private let isFullAccess: @MainActor () -> Bool
    private let now: () -> Date
    private var running: Task<Void, Never>?
    private var progress: LibraryEstimateProgress?
    private var runNumber = 0
    /// What Empty Bin freed since the run started. Its answers count those bytes (it started before the empty), so the
    /// library now is the answer minus them, and the plan the person crossed is known from the answer.
    private var freedSinceStart: Int64 = 0
    /// The counts of the run, and the counts taken again after an empty.
    private var runCounts: (photos: Int, videos: Int)?
    private var recounted: (photos: Int, videos: Int)?
    private var recount: Task<Void, Never>?
    private var runMilliseconds = 0

    /// `estimator` is a fake in tests; `counter` gives the two exact counts (nil: keep the counts of the run).
    init(defaults: UserDefaults = .standard,
         estimator: ((LibraryEstimateProgress) async -> LibraryEstimateRun)? = nil,
         counter: (() async -> (photos: Int, videos: Int)?)? = nil,
         isFullAccess: @escaping @MainActor () -> Bool = { PhotoLibraryService.shared.authStatus == .authorized },
         now: @escaping () -> Date = { Date() }) {
        self.defaults = defaults
        self.isFullAccess = isFullAccess
        self.now = now
        self.counter = counter ?? (estimator != nil ? { nil } : { await NextPlanStore.libraryCounts() })
        self.estimator = estimator ?? { progress in
            #if DEBUG
            if let gigabytes = OnboardingFlowLaunch.savingsGigabytes {
                let library = LibraryEstimate(photos: 44_801, videos: 3_412,
                                              bytes: Int64(gigabytes * Double(ICloudTier.bytesPerGB)))
                return LibraryEstimateRun(estimate: library, failure: nil, milliseconds: 0)
            }
            #endif
            return await LibrarySizeEstimator.run(progress: progress)
        }
    }

    /// The two exact counts, off the main actor. A lazy fetch: `count` does not walk the library.
    private nonisolated static func libraryCounts() async -> (photos: Int, videos: Int)? {
        #if DEBUG
        if OnboardingFlowLaunch.savingsGigabytes != nil { return nil }
        #endif
        return await Task.detached(priority: .utility) {
            (photos: PHAsset.fetchAssets(with: .image, options: nil).count,
             videos: PHAsset.fetchAssets(with: .video, options: nil).count)
        }.value
    }

    // MARK: The estimate

    /// Starts the estimate when the bin opens. It runs in the background (the estimator is a utility task, off the main
    /// thread) and the screen never waits for it. The first answer shows after the first round; the full answer
    /// replaces it. An estimate under an hour old stays, so a new bin open does not make a new one. A start while one
    /// runs does nothing.
    func startEstimate() {
        guard isFullAccess() else {
            estimate = nil
            estimateDate = nil
            return
        }
        if isFresh { return }
        guard running == nil else { return }
        if estimate != nil { estimate = nil; estimateDate = nil }   // older than an hour
        resetRunFacts()
        runNumber += 1
        let number = runNumber
        let progress = LibraryEstimateProgress { [weak self] first in
            Task { @MainActor [weak self] in self?.firstAnswer(first, run: number) }
        }
        self.progress = progress
        running = Task { [weak self, estimator] in
            let run = await estimator(progress)
            self?.finished(run)
        }
    }

    private var isFresh: Bool {
        guard estimate != nil, let date = estimateDate else { return false }
        return now().timeIntervalSince(date) < Self.keepSeconds
    }

    private func resetRunFacts() {
        freedSinceStart = 0
        runCounts = nil
        recounted = nil
        recount = nil
        runMilliseconds = 0
    }

    private func firstAnswer(_ library: LibraryEstimate, run number: Int) {
        guard number == runNumber, running != nil, estimate == nil else { return }
        take(library)
    }

    private func finished(_ run: LibraryEstimateRun) {
        running = nil
        progress = nil
        runMilliseconds = run.milliseconds
        if let library = run.estimate { take(library) }
    }

    /// Takes an answer of the run: what it says, minus what was emptied since it started.
    private func take(_ library: LibraryEstimate) {
        if freedSinceStart > 0 {
            // An empty happened while the estimate ran: the answer is S + C of that empty. Keep the crossing.
            if let tier = NextPlanMath.target(below: Double(library.bytes) / NextPlanMath.gb) { saveAimIfLarger(tier) }
        }
        runCounts = (library.photos, library.videos)
        estimate = max(library.bytes - freedSinceStart, 0)
        estimateDate = now()
    }

    /// The newest round of a run that still runs.
    private func takeLatest() {
        if running != nil, let latest = progress?.estimate { take(latest) }
    }

    /// An Empty Bin freed `bytes`. The library is the estimate minus them. The estimate is NOT made again on that
    /// screen; only the two counts are taken again.
    func binWasEmptied(freed bytes: Int64) {
        guard estimate != nil || running != nil else { return }
        if let estimate { self.estimate = max(estimate - bytes, 0) }
        if running != nil { freedSinceStart += max(bytes, 0) }
        recount = Task { [weak self, counter] in
            if let counts = await counter() { self?.recounted = counts }
        }
    }

    // MARK: The shared answer (the savings screen)

    /// The library as this store knows it now, or nil: no run yet, no round done, or older than an hour.
    var sharedEstimate: LibraryEstimate? {
        guard isFullAccess() else { return nil }
        takeLatest()
        guard isFresh, let estimate, let counts = recounted ?? runCounts else { return nil }
        return LibraryEstimate(photos: counts.photos, videos: counts.videos, bytes: estimate)
    }

    /// The answer of the shared run, waiting for its end when it still runs. Nil: there is no answer and no run on its
    /// way, so the caller may start its own. It never starts a run.
    func sharedRun() async -> LibraryEstimateRun? {
        guard isFullAccess(), running != nil || isFresh else { return nil }
        if let running { await running.value }
        if let recount { await recount.value }
        guard let library = sharedEstimate else { return nil }
        return LibraryEstimateRun(estimate: library, failure: nil, milliseconds: runMilliseconds)
    }

    /// The savings screen made its own run: keep its answer, so the bin shows the same library.
    func adopt(_ library: LibraryEstimate) {
        guard isFullAccess(), running == nil, !isFresh else { return }
        resetRunFacts()
        take(library)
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
        takeLatest()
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
