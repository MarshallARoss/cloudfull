//
//  NextPlanMathTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// The math of the screen after Empty Bin and of the bin card (1.3.15). Libraries and plans are in iCloud GB (binary); cleared files are decimal GB.
@Suite("NextPlanMathTests")
struct NextPlanMathTests {
    /// iCloud GB: a library, a plan, "to go".
    private func gb(_ value: Double) -> Int64 { Int64(value * Double(ICloudTier.bytesPerGB)) }
    /// Decimal GB: a size of files.
    private func file(_ value: Double) -> Int64 { Int64(value * 1e9) }

    private func screen(s: Double?, t: Double, c: Double, reached: Set<String> = []) -> NextPlanScreen {
        NextPlanMath.screen(librarySize: s.map(gb), clearedTotal: file(t), clearedNow: file(c), reachedBefore: reached)
    }

    @Test("Target: the largest plan of 50 GB or more that is smaller than the library")
    func target() {
        #expect(NextPlanMath.target(below: 40) == nil)
        #expect(NextPlanMath.target(below: 50) == nil, "a library of exactly 50 GB has no smaller plan")
        #expect(NextPlanMath.target(below: 62) == .gb50)
        #expect(NextPlanMath.target(below: 200) == .gb50)
        #expect(NextPlanMath.target(below: 201) == .gb200)
        #expect(NextPlanMath.target(below: 2_500) == .tb2)
        #expect(NextPlanMath.target(below: 7_000) == .tb6)
    }

    @Test("Screen 3: a plan is near. The bar is T / (T + to go), and the label counts the GB to go")
    func planScreen() {
        // Library now 78 GB, 12 GB cleared just now and in total: 28 GB to the 50 GB plan.
        guard case .plan(let tier, let toGo, let fraction) = screen(s: 78, t: 12, c: 12) else { Issue.record("not a plan screen"); return }
        #expect(tier == .gb50)
        #expect(toGo == gb(28))
        #expect(abs(fraction - Double(file(12)) / Double(file(12) + gb(28))) < 1e-9)
    }

    @Test("T, not C, drives the bar, so it never goes back from one empty to the next")
    func barUsesTheTotal() {
        guard case .plan(_, _, let first) = screen(s: 78, t: 12, c: 12),
              case .plan(_, _, let second) = screen(s: 73, t: 17, c: 5) else { Issue.record("not plan screens"); return }
        #expect(second > first)
        // A small empty after a big one: the bar still holds the total.
        guard case .plan(_, _, let third) = screen(s: 72, t: 18, c: 1) else { Issue.record("not a plan screen"); return }
        #expect(third > second)
    }

    @Test("Screen 4: over 50 GB to go shows a near goal above T, with the bar T / goal")
    func farScreen() {
        guard case .near(let goal, let toGo, let fraction) = screen(s: 260, t: 12, c: 12) else { Issue.record("not a near screen"); return }
        #expect(goal == 25)
        #expect(toGo == gb(60))
        #expect(abs(fraction - 12.0 / 25.0) < 1e-9)
        guard case .near(let next, _, _) = screen(s: 270, t: 25, c: 13) else { Issue.record("not a near screen"); return }
        #expect(next == 50, "T equal to a goal moves to the next goal")
    }

    @Test("Near goals: 25, 50, 100, 200, 300 and on")
    func nearGoals() {
        #expect(NextPlanMath.nearGoal(above: 0) == 25)
        #expect(NextPlanMath.nearGoal(above: 24.9) == 25)
        #expect(NextPlanMath.nearGoal(above: 25) == 50)
        #expect(NextPlanMath.nearGoal(above: 50) == 100)
        #expect(NextPlanMath.nearGoal(above: 100) == 200)
        #expect(NextPlanMath.nearGoal(above: 199) == 200)
        #expect(NextPlanMath.nearGoal(above: 200) == 300)
        #expect(NextPlanMath.nearGoal(above: 1_234) == 1_300)
    }

    @Test("The limit between plan and near is 50 GB to go, and 50 exactly is still a plan")
    func farLimit() {
        if case .plan = screen(s: 100, t: 5, c: 5) {} else { Issue.record("50 GB to go must be a plan screen") }
        if case .near = screen(s: 101, t: 5, c: 5) {} else { Issue.record("51 GB to go must be a near screen") }
    }

    @Test("Screen 5: no estimate, a small library, or more than 12 TB")
    func totalScreen() {
        #expect(screen(s: nil, t: 12, c: 12) == .total)
        #expect(screen(s: 20, t: 2, c: 2) == .total)
        #expect(screen(s: 30, t: 5, c: 5) == .total, "30 + 5 is under 50")
        #expect(screen(s: 12_300, t: 5, c: 5) == .total)
    }

    @Test("Screen 6: reached at 0.95 of the plan or less, and the library was over the plan before")
    func reachedScreen() {
        // 47.5 GB is exactly 0.95 of 50 GB: reached. The bin held 15 GB, so the library was 62.5 GB before.
        let atEdge = screen(s: 47.5, t: 15, c: 15)
        #expect(atEdge == .reached(tier: .gb50, fitsBefore: .gb200))
        // Just above 0.95: not "You did it!". The library fits the plan, so there is no "to go": a full bar.
        guard case .plan(let tier, let toGo, _) = screen(s: 47.6, t: 15, c: 15) else { Issue.record("not a plan screen"); return }
        #expect(tier == .gb50)
        #expect(toGo == 0)
        // Exactly the plan, and the library was over before: still a full bar.
        guard case .plan(_, let toGoAtTarget, let full) = screen(s: 50, t: 15, c: 15) else { Issue.record("not a plan screen"); return }
        #expect(toGoAtTarget == 0 && full == 1)
        // Just over the plan: the least shown is About 1 GB to go.
        guard case .plan(_, let toGoOver, _) = screen(s: 50.2, t: 15, c: 15) else { Issue.record("not a plan screen"); return }
        #expect(toGoOver == ICloudTier.bytesPerGB)
        // The library was not over the plan before this empty: nothing was reached now.
        #expect(screen(s: 40, t: 5, c: 5) == .total)
        // A 200 GB plan, from a 220 GB library; a 2 TB plan, from a 2,090 GB library.
        #expect(screen(s: 190, t: 300, c: 30) == .reached(tier: .gb200, fitsBefore: .tb2))
        #expect(screen(s: 190, t: 2_100, c: 2_100) == .reached(tier: .tb2, fitsBefore: .tb6))
    }

    @Test("Reached shows once per plan; later it goes to the next target below or to the total")
    func reachedOnlyOnce() {
        let once = screen(s: 45, t: 20, c: 20, reached: ["50GB"])
        #expect(once == .total, "no plan below 50 GB: the total screen")
        let lower = screen(s: 190, t: 300, c: 30, reached: ["200GB"])
        if case .plan(let tier, _, _) = lower { #expect(tier == .gb50) } else if case .near = lower {} else { Issue.record("expected the next target below") }
        // Another plan is still new.
        #expect(screen(s: 45, t: 20, c: 20, reached: ["200GB"]) == .reached(tier: .gb50, fitsBefore: .gb200))
    }

    @Test("The screen kinds, for the analytics words")
    func kinds() {
        #expect(screen(s: 78, t: 12, c: 12).kind == "plan")
        #expect(screen(s: 260, t: 12, c: 12).kind == "near")
        #expect(screen(s: nil, t: 12, c: 12).kind == "total")
        #expect(screen(s: 47.5, t: 15, c: 15).kind == "reached")
    }

    // MARK: The bin card

    @Test("The bin card: a plan bar of pending / (S - target), capped at 1")
    func binCardPlan() {
        // Library 62 GB, bin 6 GB: half of the 12 GB to the 50 GB plan.
        let card = NextPlanMath.binCard(librarySize: gb(62), clearedTotal: 0, pendingBytes: gb(6))
        #expect(card?.isPlan == true)
        #expect(card?.tier == .gb50)
        #expect(abs((card?.fraction ?? 0) - 0.5) < 1e-9)
        #expect(NextPlanMath.binCard(librarySize: gb(62), clearedTotal: 0, pendingBytes: gb(30))?.fraction == 1)
    }

    @Test("The bin card of a far goal: (T + pending) / goal, with a near goal label")
    func binCardFar() {
        let card = NextPlanMath.binCard(librarySize: gb(300), clearedTotal: file(10), pendingBytes: file(5))
        #expect(card?.isPlan == false)
        #expect(card?.goalGB == 25)
        #expect(abs((card?.fraction ?? 0) - 15.0 / 25.0) < 1e-9)
    }

    @Test("No bin card: no estimate, a small library, or a bin under 0.5 GB")
    func binCardNone() {
        #expect(NextPlanMath.binCard(librarySize: nil, clearedTotal: 0, pendingBytes: gb(6)) == nil)
        #expect(NextPlanMath.binCard(librarySize: gb(40), clearedTotal: 0, pendingBytes: gb(6)) == nil)
        #expect(NextPlanMath.binCard(librarySize: gb(62), clearedTotal: 0, pendingBytes: file(0.4)) == nil)
        #expect(NextPlanMath.binCard(librarySize: gb(62), clearedTotal: 0, pendingBytes: file(0.5)) != nil)
    }

    @Test("The GB-to-go band has four values only")
    func bands() {
        #expect(NextPlanMath.toGoBand(bytes: gb(1)) == "0-10")
        #expect(NextPlanMath.toGoBand(bytes: gb(10)) == "10-25")
        #expect(NextPlanMath.toGoBand(bytes: gb(24.9)) == "10-25")
        #expect(NextPlanMath.toGoBand(bytes: gb(25)) == "25-50")
        #expect(NextPlanMath.toGoBand(bytes: gb(50)) == "50+")
        #expect(NextPlanMath.toGoBand(bytes: gb(900)) == "50+")
    }

    @Test("The yearly saving is the price of the plan that held the library minus the price of the plan it fits now")
    func yearlySaving() {
        let usd = ICloudPriceTable.shared.fallback
        let saving = NextPlanMath.yearlySaving(from: .gb200, to: .gb50, prices: usd)
        #expect(saving?.amount == Decimal(string: "24"))   // 2.99 x 12 minus 0.99 x 12
        // A country that sells no 50 GB plan gets no money card.
        let noFifty = ICloudPriceEntry(currency: "ZZZ", monthly: [.gb200: 3])
        #expect(NextPlanMath.yearlySaving(from: .gb200, to: .gb50, prices: noFifty) == nil)
    }

    @Test("A plan after the target is the one that held the library before")
    func fitsAbove() {
        #expect(NextPlanMath.fitsTier(above: .gb50) == .gb200)
        #expect(NextPlanMath.fitsTier(above: .gb200) == .tb2)
        #expect(NextPlanMath.fitsTier(above: .tb2) == .tb6)
    }
}
