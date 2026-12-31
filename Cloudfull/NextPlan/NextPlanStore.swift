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

/// One asset that Empty Bin deleted, as the library lost it.
struct EmptiedAsset: Equatable, Sendable {
    /// The bytes of ALL the resources of the deleted asset, as the estimate counts them.
    let libraryBytes: Int64
    /// The smaller copy a shrink made of it, or 0.
    let replacementBytes: Int64
    /// When the asset went to the bin. A shrunk original goes there when its copy is ready.
    let queuedAt: Date
}

/// What an Empty Bin that deleted something does before "You cleared".
@MainActor
enum AfterEmptyBin {
    /// The library loses what was deleted, and path B saves that its bin was emptied. Nothing waits here: the app can
    /// end at any moment, and the first Empty Bin must not be lost. True: path B's first Empty Bin.
    static func save(freed: Int64, gone: [EmptiedAsset], isEstimated: Bool, nextPlan: NextPlanStore,
                     startPath: StartPathStore) -> Bool {
        // The estimate is not made again on this screen. First: the savings screen that path B starts needs it.
        nextPlan.binWasEmptied(freed: freed, gone: gone)
        return startPath.binWasEmptied(bytes: freed, isEstimated: isEstimated)
    }
}

/// The estimated library, for the bin card, the screen after Empty Bin and the savings screen: one shared run, so the
/// screens agree. The numbers live in memory only: a person's library size never goes to disk. Only the names of the plans already shown on screen 6 are saved.
@MainActor
final class NextPlanStore: ObservableObject {
    static let shared = NextPlanStore(onFinalEstimate: { bytes in
        // The price of this person follows the plan the library needs.
        SavingsPlanPrice.note(bytes: bytes, defaults: .standard)
        #if DEBUG
        // A made-up size from a debug argument must not go out as real.
        if OnboardingFlowLaunch.usesDebugSavings { return }
        #endif
        AdEvents.shared.checkPlanTiers(AdPlanTier.met(byBytes: bytes))
    })

    /// The tier names that already showed "You did it!" (`50GB`, `200GB`, `2TB`, `6TB`). Nothing else is saved.
    static let reachedKey = "nextPlan.reached"
    /// The plan the person walks to: the tier NAME only, never a size. Written when the target is known, cleared when
    /// the plan is reached. It keeps the crossing: 51 GB, clear 2, clear 2 ends in "You did it!".
    static let aimKey = "nextPlan.aim"
    /// One estimate is kept this long in memory (1 hour), minus what was emptied.
    static let keepSeconds: TimeInterval = 3_600
    /// "You cleared" shows at once. The longest its plan bar waits for a run that is still on its way.
    nonisolated static let planBarWaitLimit: Duration = .seconds(10)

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
    /// When the run started. A shrink copy made before this is in the answer of the run.
    private var runStarted: Date?
    /// The bytes the library lost at the last Empty Bin.
    private var lastLibraryFreed: Int64?
    /// The bin sheet is closed. Then a run that nobody waits for pauses, so its reads do not run next to the feed.
    /// True from the start: no run exists before the first bin open.
    private var binIsClosed = true
    /// The run is (also) the early one for the plan-size ad events: it goes on while the bin is closed, when
    /// `earlyMayRun` says so.
    private var runIsEarly = false
    /// The run was started by `startEarlyEstimate`.
    private var runBeganEarly = false
    private var earlyMayRun = false
    /// Gets every finished estimate, after what was emptied is taken off. Live: the plan-size ad events.
    private let onFinalEstimate: @MainActor (Int64) -> Void
    private var waiters = 0
    /// Empty Bin reads the sizes of what it deletes, then asks iOS to delete. No new round of the run starts until the
    /// app is no longer active (the question of iOS is up) or iOS answered. A round that already runs ends first.
    private var readsBinSizes = false

    /// `estimator` is a fake in tests; `counter` gives the two exact counts (nil: keep the counts of the run).
    init(defaults: UserDefaults = .standard,
         estimator: ((LibraryEstimateProgress) async -> LibraryEstimateRun)? = nil,
         counter: (() async -> (photos: Int, videos: Int)?)? = nil,
         isFullAccess: @escaping @MainActor () -> Bool = { PhotoLibraryService.shared.authStatus == .authorized },
         now: @escaping () -> Date = { Date() },
         onFinalEstimate: @escaping @MainActor (Int64) -> Void = { _ in }) {
        self.onFinalEstimate = onFinalEstimate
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
    /// thread). The bin card shows the first answer after the first round; the full answer replaces it. An estimate
    /// under an hour old stays, so a new bin open does not make a new one. A start while one runs goes on with it (the
    /// close of the bin paused it); a run that started over an hour ago is made again.
    func startEstimate() {
        guard isFullAccess() else {
            estimate = nil
            estimateDate = nil
            return
        }
        binIsClosed = false
        if running != nil, let started = runStarted, now().timeIntervalSince(started) >= Self.keepSeconds {
            running?.cancel()
            running = nil
            estimate = nil
            estimateDate = nil
        }
        applyPause()
        if isFresh { return }
        guard running == nil else { return }
        startRun(early: false)
    }

    /// The size estimate for the plan-size ad events, for a person who did not open the bin: one worker, low priority.
    /// A fresh answer is handed over with no run; a run that is there goes on as the early one too. Never a second run.
    func startEarlyEstimate() {
        guard isFullAccess() else { return }
        if running != nil {
            runIsEarly = true
            applyPause()
            return
        }
        if isFresh, let estimate {
            onFinalEstimate(estimate)
            return
        }
        startRun(early: true)
    }

    /// True while a run is on its way.
    var isEstimating: Bool { running != nil }

    /// Whether the early run may read now (no scrolling, nothing on screen that it could slow).
    func setEarlyMayRun(_ may: Bool) {
        guard may != earlyMayRun else { return }
        earlyMayRun = may
        applyPause()
    }

    private func startRun(early: Bool) {
        if estimate != nil { estimate = nil; estimateDate = nil }   // older than an hour
        resetRunFacts()
        runIsEarly = early
        runBeganEarly = early
        runNumber += 1
        let number = runNumber
        runStarted = now()
        let progress = LibraryEstimateProgress { [weak self] first in
            Task { @MainActor [weak self] in self?.firstAnswer(first, run: number) }
        }
        self.progress = progress
        applyPause()   // before the run starts: its first round already has the right worker count
        running = Task { [weak self, estimator] in
            let run = await estimator(progress)
            self?.finished(run, number: number)
        }
    }

    /// The bin sheet closed. A run that nobody waits for pauses between two rounds, and goes on at the next bin open or
    /// when a screen waits for its answer.
    func binClosed() {
        binIsClosed = true
        applyPause()
    }

    /// The run pauses while Empty Bin reads sizes and asks iOS (`readingBinSizes`), and while the bin is closed and nobody waits for the answer. The
    /// early run goes on with the bin closed while `earlyMayRun`, with one worker; a bin or a screen that waits takes
    /// the normal count from the next round. A run that saw an Empty Bin goes on to its end, with one worker: its answer
    /// saves the plan that this empty reached.
    private func applyPause() {
        let nobodyWaits = waiters == 0 && binIsClosed
        let owesAPlan = freedSinceStart > 0
        progress?.workers = nobodyWaits && (runIsEarly || owesAPlan) ? 1 : nil
        progress?.isPaused = readsBinSizes || (nobodyWaits && !owesAPlan && !(runIsEarly && earlyMayRun))
    }

    /// Somebody uses the sizes of the deleted assets: full access, and an estimate or a run to take them from.
    var wantsEmptiedSizes: Bool { isFullAccess() && (estimate != nil || running != nil) }

    /// Empty Bin starts its size reads (true), or the question of iOS is up or answered (false).
    func readingBinSizes(_ reading: Bool) {
        readsBinSizes = reading
        applyPause()
    }

    /// Waits for the end of the run that is on its way, up to `limit` (nil: no limit). It stops when the caller is
    /// cancelled.
    private func waitForRunToEnd(upTo limit: Duration?) async {
        waiters += 1
        applyPause()
        // Steps, not a clock: the time that the app is away does not use up the limit.
        let step = Duration.milliseconds(50)
        var waited = Duration.zero
        while running != nil, !Task.isCancelled, limit.map({ waited < $0 }) ?? true {
            try? await Task.sleep(for: step)
            waited += step
        }
        waiters -= 1
        applyPause()
    }

    /// The plan bar of "You cleared" shows a library number only from a finished run, so it waits for one.
    func waitForRun(upTo limit: Duration = NextPlanStore.planBarWaitLimit) async {
        guard running != nil else { return }
        await waitForRunToEnd(upTo: limit)
    }

    private var isFresh: Bool {
        guard estimate != nil, let date = estimateDate else { return false }
        return now().timeIntervalSince(date) < Self.keepSeconds
    }

    private func resetRunFacts() {
        freedSinceStart = 0
        lastLibraryFreed = nil
        runStarted = nil
        runCounts = nil
        recounted = nil
        recount = nil
        runMilliseconds = 0
        runIsEarly = false
        runBeganEarly = false
    }

    private func firstAnswer(_ library: LibraryEstimate, run number: Int) {
        guard number == runNumber, running != nil, estimate == nil else { return }
        take(library, isFinal: false)
    }

    private func finished(_ run: LibraryEstimateRun, number: Int) {
        guard number == runNumber else { return }
        running = nil
        progress = nil
        runMilliseconds = run.milliseconds
        if let library = run.estimate {
            take(library, isFinal: true)
        } else if run.failure == .cancelled {
            // The run ended itself after a long pause. Its early answer goes, so the next bin open starts a new run.
            estimate = nil
            estimateDate = nil
        }
    }

    /// Takes an answer of the run: what it says, minus what was emptied since it started. Only a final answer saves a
    /// plan to walk to.
    private func take(_ library: LibraryEstimate, isFinal: Bool) {
        if isFinal, freedSinceStart > 0 {
            // An empty happened while the estimate ran: the answer is S + C of that empty. Keep the crossing.
            if let tier = NextPlanMath.target(below: Double(library.bytes) / NextPlanMath.gb) { saveAimIfLarger(tier) }
        }
        runCounts = (library.photos, library.videos)
        estimate = max(library.bytes - freedSinceStart, 0)
        estimateDate = now()
        if isFinal, let estimate { onFinalEstimate(estimate) }
    }

    /// The newest round of a run that still runs.
    private func takeLatest() {
        if running != nil, let latest = progress?.estimate { take(latest, isFinal: false) }
    }

    /// An Empty Bin freed `bytes` (what the screen says) and deleted `gone`. The library is the estimate minus what it
    /// lost: all the resources of each deleted asset, and for a shrunk video minus its copy when the run started before
    /// the copy was made. With no `gone`, `bytes`. The estimate is NOT made again; only the two counts are taken again.
    func binWasEmptied(freed bytes: Int64, gone: [EmptiedAsset] = []) {
        lastLibraryFreed = nil
        guard estimate != nil || running != nil else { return }
        let lost = gone.isEmpty ? bytes : Self.libraryLoss(gone, runStarted: runStarted)
        lastLibraryFreed = lost
        let bytes = lost
        if let estimate { self.estimate = max(estimate - bytes, 0) }
        if running != nil {
            freedSinceStart += max(bytes, 0)
            applyPause()
        }
        recount = Task { [weak self, counter] in
            if let counts = await counter() { self?.recounted = counts }
        }
    }

    /// What the library lost, against an estimate of a run that started at `runStarted`.
    static func libraryLoss(_ gone: [EmptiedAsset], runStarted: Date?) -> Int64 {
        gone.reduce(Int64(0)) { sum, asset in
            // A copy that is older than the run is in the estimate already: the whole original goes.
            let copyIsCounted = runStarted.map { asset.queuedAt < $0 } ?? false
            return sum + max(asset.libraryBytes - (copyIsCounted ? 0 : asset.replacementBytes), 0)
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
        if running != nil { await waitForRunToEnd(upTo: nil) }
        guard running == nil else { return nil }
        if let recount { await recount.value }
        guard let library = sharedEstimate else { return nil }
        return LibraryEstimateRun(estimate: library, failure: nil, milliseconds: runMilliseconds, beganEarly: runBeganEarly)
    }

    /// The savings screen made its own run: keep its finished answer, so the bin shows the same library.
    func adopt(_ library: LibraryEstimate) {
        guard isFullAccess(), running == nil, !isFresh else { return }
        resetRunFacts()
        runStarted = now()
        take(library, isFinal: true)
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
    ///
    /// Only a finished run gives a library number here: "You did it!" is a money claim, and the savings screen that may
    /// follow waits for the same finished run, so the two name the same plan. While the run goes on: the total only.
    func screen(clearedNow: Int64, reclaimedTotal: Int64) -> NextPlanScreen {
        let library = running == nil ? estimate : nil
        let result = NextPlanMath.resolve(librarySize: library, clearedTotal: reclaimedTotal, clearedNow: clearedNow,
                                          libraryFreed: lastLibraryFreed, reachedBefore: reachedTiers, aim: aim)
        if case .reached = result.screen {} else if let target = result.target { saveAim(target) }
        return result.screen
    }

    /// Whether the run that is on its way can still end in a bar, as far as its rounds say now. No round yet: yes. A
    /// small library has no plan to go down to, so its screen shows no bar that waits.
    func mayGetABar(clearedNow: Int64, reclaimedTotal: Int64) -> Bool {
        guard let estimate else { return true }
        return NextPlanMath.resolve(librarySize: estimate, clearedTotal: reclaimedTotal, clearedNow: clearedNow,
                                    libraryFreed: lastLibraryFreed, reachedBefore: reachedTiers, aim: aim).target != nil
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
        let row = table.entry(forStorefront: code, productCurrency: Entitlements.shared.productCurrency)
        guard let saving = NextPlanMath.yearlySaving(from: fitsBefore, to: tier, prices: row.entry) else { return nil }
        let style: Decimal.FormatStyle.Currency = .currency(code: row.entry.currency)
            .precision(.fractionLength(saving.digits))
            .locale(.current)
        return saving.amount.formatted(style)
    }
}
