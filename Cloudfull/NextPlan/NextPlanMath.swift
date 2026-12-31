//
//  NextPlanMath.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// What the screen after Empty Bin shows. Pure math, Foundation only.
///
/// Two units. A library and a plan are compared in iCloud GB (binary, `gb`), as `SavingsMath`. The size of cleared
/// files and the near goals are decimal GB (`fileGB`), as iOS shows file sizes.
///
/// - `S`: the estimated library now, without what was just emptied.
/// - `T`: all the bytes Empty Bin ever freed (`TrashService.reclaimedBytes`). It includes `C`.
/// - `C`: the bytes freed just now.
enum NextPlanScreen: Equatable {
    /// Screen 3: the next stop is an iCloud plan. `toGoBytes` is at least 1 GB, or 0 when the library already fits the
    /// plan (the bar is full then). The screen shows it through `SavingsMath.deleteGB(excess:)`.
    case plan(tier: ICloudTier, toGoBytes: Int64, fraction: Double)
    /// Screen 4: the plan is far away, so the goal is a near one (25, 50, 100, 200, 300 ... GB cleared).
    case near(goalGB: Int, toGoBytes: Int64, fraction: Double)
    /// Screen 5: no estimate, or a small library. Shows the total only.
    case total
    /// Screen 6: the library now fits a smaller plan.
    case reached(tier: ICloudTier, fitsBefore: ICloudTier)

    /// The word of the analytics key `cleared.shown.<kind>`.
    var kind: String {
        switch self {
        case .plan: return "plan"
        case .near: return "near"
        case .total: return "total"
        case .reached: return "reached"
        }
    }
}

enum NextPlanMath {
    /// One iCloud GB: the library, the plans and "to go".
    static let gb = Double(ICloudTier.bytesPerGB)
    /// One GB of file size: what was cleared, the bin and the near goals.
    static let fileGB: Double = 1e9
    /// The sold plans that a library can go down to: 50 GB or more.
    static let tiers: [ICloudTier] = [.gb50, .gb200, .tb2, .tb6, .tb12]
    /// The edge of "reached": the library must be at least this far under the plan (0.95).
    static let reachedEdge = 0.95
    /// Over this many GB to go, the screen shows a near goal.
    static let farGB: Double = 50
    /// A library bigger than this has no plan to go down to.
    static let maxLibraryGB = Double(ICloudTier.tb12.capacity)
    /// "About 1 GB to go" is the least the screen shows.
    static let minToGoBytes: Int64 = ICloudTier.bytesPerGB

    /// The largest plan of 50 GB or more that is smaller than `gigabytes`. Nil for a small library.
    static func target(below gigabytes: Double) -> ICloudTier? {
        tiers.last { Double($0.capacity) < gigabytes }
    }

    /// The near goals: 25, 50, 100, 200, 300 ... The first one above `clearedGB`.
    static func nearGoal(above clearedGB: Double) -> Int {
        for goal in [25, 50, 100] where Double(goal) > clearedGB { return goal }
        var goal = 200
        while Double(goal) <= clearedGB { goal += 100 }
        return goal
    }

    /// The screen. `reachedBefore` holds the tier names that already showed screen 6 (once per tier). `aim` is the plan
    /// the person walks to (saved by name), so small steps can still cross it.
    /// - Returns `.total` when there is no estimate (`librarySize` nil).
    static func screen(librarySize s: Int64?, clearedTotal t: Int64, clearedNow c: Int64,
                       reachedBefore: Set<String> = [], aim: ICloudTier? = nil) -> NextPlanScreen {
        resolve(librarySize: s, clearedTotal: t, clearedNow: c, reachedBefore: reachedBefore, aim: aim).screen
    }

    /// The screen and the plan it aims at (nil when there is none).
    ///
    /// The computed target (the largest plan under S + C) wins when it exists and is larger than the aim. With no
    /// computed target, or one smaller than an aim that is not reached yet, the aim is the target.
    /// - `libraryFreed`: the bytes that left the library just now, when they are known. Nil: `c`.
    static func resolve(librarySize s: Int64?, clearedTotal t: Int64, clearedNow c: Int64, libraryFreed: Int64? = nil,
                        reachedBefore: Set<String> = [], aim: ICloudTier? = nil) -> (screen: NextPlanScreen, target: ICloudTier?) {
        guard let s else { return (.total, nil) }
        let library = Double(max(s, 0)) / gb
        let total = Double(max(t, c, 0)) / fileGB
        let before = library + Double(max(libraryFreed ?? c, 0)) / gb          // S + C: the library before this empty
        if before > maxLibraryGB { return (.total, nil) }
        let liveAim = aim.flatMap { reachedBefore.contains($0.analyticsName) ? nil : $0 }
        let computed = target(below: before)
        let target: ICloudTier
        var usesAim = false
        switch (computed, liveAim) {
        case (let computed?, let aim?):
            if computed.capacity > aim.capacity { target = computed } else { target = aim; usesAim = true }
        case (let computed?, nil):
            target = computed
        case (nil, let aim?):
            target = aim; usesAim = true
        case (nil, nil):
            return (.total, nil)
        }
        let capacity = Double(target.capacity)

        // Reached: the library is at least 5 percent under the plan, and it was over before this empty (or it is the
        // plan the person walked to in small steps).
        if library <= reachedEdge * capacity, before > capacity || usesAim {
            if !reachedBefore.contains(target.analyticsName) {
                return (.reached(tier: target, fitsBefore: fitsTier(above: target)), target)
            }
            // Shown already for this plan: go to the next target below, or the total.
            guard let lower = Self.target(below: library) else { return (.total, nil) }
            return (farOrPlan(library: library, target: lower, total: total), lower)
        }
        return (farOrPlan(library: library, target: target, total: total), target)
    }

    /// The screen after Empty Bin is made only for an empty that freed space (or path B's first), and only while the
    /// bin sheet is up. With the sheet gone nobody sees it, so nothing is made and nothing is counted.
    static func mayMakeScreen(freedBytes: Int64, firstOfPathB: Bool, binSheetIsUp: Bool) -> Bool {
        (freedBytes > 0 || firstOfPathB) && binSheetIsUp
    }

    private static func farOrPlan(library: Double, target: ICloudTier, total: Double) -> NextPlanScreen {
        let toGo = max(library - Double(target.capacity), 0)
        // The library fits the plan, but not yet by the 5 percent of "You did it!": a full bar and no "to go", so this
        // screen never says that there is still something to clear for a plan the savings screen says fits.
        if toGo == 0 { return .plan(tier: target, toGoBytes: 0, fraction: 1) }
        let toGoBytes = max(Int64(toGo * gb), minToGoBytes)
        if toGo > farGB {
            let goal = nearGoal(above: total)
            return .near(goalGB: goal, toGoBytes: toGoBytes, fraction: clamp(total / Double(goal)))
        }
        // The bar uses the total, so it never goes back from one empty to the next.
        let totalNow = total * fileGB
        let fraction = totalNow / (totalNow + Double(toGoBytes))
        return .plan(tier: target, toGoBytes: toGoBytes, fraction: clamp(fraction))
    }

    /// The next sold plan above `tier`: the one that held the library before.
    static func fitsTier(above tier: ICloudTier) -> ICloudTier {
        guard let index = tiers.firstIndex(of: tier), index + 1 < tiers.count else { return tier }
        return tiers[index + 1]
    }

    static func clamp(_ value: Double) -> Double { min(max(value.isFinite ? value : 0, 0), 1) }

    // MARK: The bin card (screen 2)

    /// What the card at the top of the bin shows, or nil when there is no plan and no near goal.
    struct BinCard: Equatable {
        let fraction: Double
        /// The right label: a plan ("50 GB plan") or a near goal ("25 GB cleared").
        let isPlan: Bool
        let tier: ICloudTier?
        let goalGB: Int?
    }

    /// The card. `pendingBytes` is what the bin holds now. The bar is how far this bin takes the person.
    static func binCard(librarySize s: Int64?, clearedTotal t: Int64, pendingBytes p: Int64, aim: ICloudTier? = nil) -> BinCard? {
        guard let s, p >= 500_000_000 else { return nil }
        let library = Double(max(s, 0)) / gb
        guard library <= maxLibraryGB else { return nil }
        // The same goal as the next screen: the computed plan, unless a larger-or-equal aim is still walked to.
        let computed = target(below: library)
        let goal: ICloudTier
        switch (computed, aim) {
        case (let c?, let a?): goal = c.capacity > a.capacity ? c : a
        case (let c?, nil): goal = c
        case (nil, let a?): goal = a
        case (nil, nil): return nil
        }
        let target = goal
        let toGo = library - Double(target.capacity)
        let pending = Double(p) / gb
        if toGo > farGB {
            let total = Double(max(t, 0)) / fileGB
            let goal = nearGoal(above: total)
            return BinCard(fraction: clamp((total + Double(p) / fileGB) / Double(goal)), isPlan: false, tier: nil, goalGB: goal)
        }
        return BinCard(fraction: toGo <= 0 ? 1 : clamp(pending / max(toGo, 1)), isPlan: true, tier: target, goalGB: nil)
    }

    /// `cleared.gbToGo`: the GB to the next plan as a band only.
    static func toGoBand(bytes: Int64) -> String {
        let gigabytes = Double(bytes) / gb
        switch gigabytes {
        case ..<10: return "0-10"
        case ..<25: return "10-25"
        case ..<50: return "25-50"
        default: return "50+"
        }
    }

    /// The yearly saving of screen 6: the price of the plan that held the library before, minus the price of the plan
    /// it fits now. Nil when the country has no price for either plan.
    static func yearlySaving(from fitsBefore: ICloudTier, to tier: ICloudTier, prices: ICloudPriceEntry) -> (amount: Decimal, digits: Int)? {
        guard prices.monthly[fitsBefore] != nil, prices.monthly[tier] != nil else { return nil }
        let digits = SavingsMath.digits(for: prices)
        let saving = SavingsMath.yearly(fitsBefore, in: prices, digits: digits) - SavingsMath.yearly(tier, in: prices, digits: digits)
        return saving > 0 ? (saving, digits) : nil
    }
}
