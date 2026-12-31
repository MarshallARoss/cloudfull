//
//  ReviewPromptPolicyTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// The policy is pure, and the store takes its own `UserDefaults` suite, so
/// nothing here touches `UserDefaults.standard` and no suite needs `.serialized`.
@Suite("ReviewPromptPolicyTests")
struct ReviewPromptPolicyTests {

    private static let now = Date(timeIntervalSince1970: 1_800_000_000)
    private static let day: TimeInterval = 24 * 60 * 60

    /// A state where every gate is open.
    private func open(_ edit: (inout ReviewPromptState) -> Void = { _ in }) -> ReviewPromptState {
        var state = ReviewPromptState(
            entitled: true,
            installDate: Self.now.addingTimeInterval(-3 * Self.day),
            now: Self.now,
            lastRequestDate: nil,
            lastRequestVersion: nil,
            currentVersion: "1.3.9",
            isOnboarding: false,
            isPaywallShown: false,
            isSheetPresented: false,
            isAppActive: true
        )
        edit(&state)
        return state
    }

    private let bigBin = ReviewPromptTrigger.binEmptied(bytesFreed: 500_000_000)

    @Test("Fix 7: the rating question waits while a streak full screen is up")
    func waitsForStreakScreen() {
        #expect(!ReviewPromptPolicy.shouldAsk(bigBin, state: open { $0.isStreakScreenUp = true }))
        #expect(ReviewPromptPolicy.shouldAsk(bigBin, state: open { $0.isStreakScreenUp = false }))
    }

    // MARK: Triggers

    @Test("Each trigger asks when every gate is open")
    func eachTrigger() {
        #expect(ReviewPromptPolicy.shouldAsk(bigBin, state: open()))
        #expect(ReviewPromptPolicy.shouldAsk(.shrinkFinished, state: open()))
        #expect(ReviewPromptPolicy.shouldAsk(.reachedHistoryEnd, state: open()))
    }

    @Test("The analytics kind of each trigger")
    func analyticsKinds() {
        #expect(bigBin.analyticsKind == .binEmptied)
        #expect(ReviewPromptTrigger.shrinkFinished.analyticsKind == .shrinkFinished)
        #expect(ReviewPromptTrigger.reachedHistoryEnd.analyticsKind == .historyEnd)
        #expect(Usage.ReviewTrigger.binEmptied.rawValue == "binEmptied")
        #expect(Usage.ReviewTrigger.shrinkFinished.rawValue == "shrinkFinished")
        #expect(Usage.ReviewTrigger.historyEnd.rawValue == "historyEnd")
    }

    // MARK: 100 MB edge (decimal)

    @Test("Bin empty: 100 MB exactly asks, one byte less does not")
    func binThresholdEdge() {
        #expect(ReviewPromptPolicy.minimumBinBytesFreed == 100_000_000)
        #expect(ReviewPromptPolicy.shouldAsk(.binEmptied(bytesFreed: 100_000_000), state: open()))
        #expect(!ReviewPromptPolicy.shouldAsk(.binEmptied(bytesFreed: 99_999_999), state: open()))
        #expect(!ReviewPromptPolicy.shouldAsk(.binEmptied(bytesFreed: 0), state: open()))
    }

    @Test("The 100 MB rule is for the bin only")
    func thresholdIsBinOnly() {
        #expect(ReviewPromptPolicy.shouldAsk(.shrinkFinished, state: open()))
        #expect(ReviewPromptPolicy.shouldAsk(.reachedHistoryEnd, state: open()))
    }

    // MARK: Gates

    @Test("Not entitled never asks")
    func notEntitled() {
        let state = open { $0.entitled = false }
        #expect(!ReviewPromptPolicy.shouldAsk(bigBin, state: state))
        #expect(!ReviewPromptPolicy.shouldAsk(.shrinkFinished, state: state))
        #expect(!ReviewPromptPolicy.shouldAsk(.reachedHistoryEnd, state: state))
    }

    @Test("Entitled means trial or paid")
    func entitledAccess() {
        let trial = Access.monthly(expiresAt: nil, isTrial: true, willAutoRenew: true, inGracePeriod: false)
        let paid = Access.monthly(expiresAt: nil, isTrial: false, willAutoRenew: true, inGracePeriod: false)
        #expect(ReviewPromptPolicy.isEntitled(trial))
        #expect(ReviewPromptPolicy.isEntitled(paid))
        #expect(ReviewPromptPolicy.isEntitled(.lifetime))
        #expect(ReviewPromptPolicy.isEntitled(.legacy))
        #expect(!ReviewPromptPolicy.isEntitled(.locked))
        #expect(!ReviewPromptPolicy.isEntitled(.unknown))
        #expect(!ReviewPromptPolicy.isEntitled(.fork))
    }

    @Test("An app that is not active does not ask")
    func inactiveApp() {
        #expect(!ReviewPromptPolicy.shouldAsk(.shrinkFinished, state: open { $0.isAppActive = false }))
    }

    @Test("A monthly plan in its grace period is entitled")
    func gracePeriodEntitled() {
        let grace = Access.monthly(expiresAt: nil, isTrial: false, willAutoRenew: true, inGracePeriod: true)
        #expect(ReviewPromptPolicy.isEntitled(grace))
    }

    @Test("Install age: 24 hours exactly asks, one second less does not")
    func installAgeEdge() {
        let exact = open { $0.installDate = Self.now.addingTimeInterval(-24 * 60 * 60) }
        let short = open { $0.installDate = Self.now.addingTimeInterval(-(24 * 60 * 60 - 1)) }
        #expect(ReviewPromptPolicy.shouldAsk(.shrinkFinished, state: exact))
        #expect(!ReviewPromptPolicy.shouldAsk(.shrinkFinished, state: short))
    }

    @Test("An unknown install date does not ask")
    func unknownInstallDate() {
        #expect(!ReviewPromptPolicy.shouldAsk(.shrinkFinished, state: open { $0.installDate = nil }))
    }

    @Test("Onboarding blocks")
    func onboardingBlocks() {
        #expect(!ReviewPromptPolicy.shouldAsk(.shrinkFinished, state: open { $0.isOnboarding = true }))
    }

    @Test("A paywall on screen blocks")
    func paywallBlocks() {
        #expect(!ReviewPromptPolicy.shouldAsk(.shrinkFinished, state: open { $0.isPaywallShown = true }))
    }

    @Test("A sheet on screen blocks")
    func sheetBlocks() {
        #expect(!ReviewPromptPolicy.shouldAsk(.reachedHistoryEnd, state: open { $0.isSheetPresented = true }))
    }

    // MARK: Once per version, 30 days apart

    @Test("Once per app version")
    func oncePerVersion() {
        // Long ago, but the same version: no.
        let same = open {
            $0.lastRequestDate = Self.now.addingTimeInterval(-400 * Self.day)
            $0.lastRequestVersion = "1.3.9"
        }
        #expect(!ReviewPromptPolicy.shouldAsk(.shrinkFinished, state: same))
        // Long ago, a different version: yes.
        let other = open {
            $0.lastRequestDate = Self.now.addingTimeInterval(-400 * Self.day)
            $0.lastRequestVersion = "1.3.8"
        }
        #expect(ReviewPromptPolicy.shouldAsk(.shrinkFinished, state: other))
    }

    @Test("30 days apart: exactly 30 asks, one second less does not")
    func spacingEdge() {
        let exact = open {
            $0.lastRequestDate = Self.now.addingTimeInterval(-30 * Self.day)
            $0.lastRequestVersion = "1.3.8"
        }
        let short = open {
            $0.lastRequestDate = Self.now.addingTimeInterval(-(30 * Self.day - 1))
            $0.lastRequestVersion = "1.3.8"
        }
        #expect(ReviewPromptPolicy.shouldAsk(.shrinkFinished, state: exact))
        #expect(!ReviewPromptPolicy.shouldAsk(.shrinkFinished, state: short))
    }

    @Test("A recent request on a new version still waits for the 30 days")
    func recentRequestNewVersion() {
        let state = open {
            $0.lastRequestDate = Self.now.addingTimeInterval(-5 * Self.day)
            $0.lastRequestVersion = "1.3.8"
        }
        #expect(!ReviewPromptPolicy.shouldAsk(.reachedHistoryEnd, state: state))
    }

    // MARK: Store (injected suite)

    @Test("The store keeps the last request in its own suite")
    func storeRoundTrip() throws {
        let name = "ReviewPromptPolicyTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = ReviewPromptStore(defaults: defaults)
        #expect(store.lastRequestDate == nil)
        #expect(store.lastRequestVersion == nil)
        store.recordRequest(date: Self.now, version: "1.3.9")
        #expect(store.lastRequestDate == Self.now)
        #expect(store.lastRequestVersion == "1.3.9")
        #expect(defaults.object(forKey: "review.lastRequestDate") != nil)
        #expect(defaults.string(forKey: "review.lastRequestVersion") == "1.3.9")
    }

    // MARK: Coordinator (scripted state, zero delay, recorder closure)

    /// Hands out the scripted states in order; the last one repeats.
    @MainActor
    private final class Script {
        var states: [ReviewPromptState]
        var reads = 0
        init(_ states: [ReviewPromptState]) { self.states = states }
        /// The scripted `now` stays as written; the coordinator's own clock is the real one and is not read by the policy tests.
        func next(_ now: Date) -> ReviewPromptState {
            defer { reads += 1 }
            return states[min(reads, states.count - 1)]
        }
    }

    private func suite() throws -> (UserDefaults, () -> Void) {
        let name = "ReviewPromptCoordinatorTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        return (defaults, { defaults.removePersistentDomain(forName: name) })
    }

    @MainActor
    private func prompt(_ script: Script, defaults: UserDefaults, recorded: Recorder) -> ReviewPrompt {
        ReviewPrompt(store: ReviewPromptStore(defaults: defaults),
                     delay: .zero,
                     stateProvider: { script.next($0) },
                     analytics: { recorded.items.append($0) })
    }

    @MainActor
    private final class Recorder { var items: [Usage.ReviewTrigger] = [] }

    @Test("Both checks pass: a request is pending, and nothing is recorded until the host marks it")
    @MainActor func requestPending() async throws {
        let (defaults, cleanup) = try suite(); defer { cleanup() }
        let recorder = Recorder()
        let p = prompt(Script([open()]), defaults: defaults, recorded: recorder)
        p.consider(.shrinkFinished)
        await p.waitForPending()
        #expect(p.pendingTrigger == .shrinkFinished)
        #expect(recorder.items.isEmpty)
        #expect(ReviewPromptStore(defaults: defaults).lastRequestVersion == nil)
        p.markRequested(.shrinkFinished)
        #expect(p.pendingTrigger == nil)
        #expect(recorder.items == [.shrinkFinished])
        #expect(ReviewPromptStore(defaults: defaults).lastRequestVersion == "1.3.9")
    }

    @Test("The second check fails: no request and nothing recorded")
    @MainActor func secondCheckFails() async throws {
        let (defaults, cleanup) = try suite(); defer { cleanup() }
        let recorder = Recorder()
        let script = Script([open(), open { $0.isPaywallShown = true }])
        let p = prompt(script, defaults: defaults, recorded: recorder)
        p.consider(.reachedHistoryEnd)
        await p.waitForPending()
        #expect(p.pendingTrigger == nil)
        #expect(recorder.items.isEmpty)
        #expect(ReviewPromptStore(defaults: defaults).lastRequestDate == nil)
    }

    @Test("stillValid false after the delay: no request")
    @MainActor func stillValidFalse() async throws {
        let (defaults, cleanup) = try suite(); defer { cleanup() }
        let p = prompt(Script([open()]), defaults: defaults, recorded: Recorder())
        p.consider(.reachedHistoryEnd, stillValid: { false })
        await p.waitForPending()
        #expect(p.pendingTrigger == nil)
    }

    @Test("Two quick calls make one request")
    @MainActor func twoQuickCalls() async throws {
        let (defaults, cleanup) = try suite(); defer { cleanup() }
        let recorder = Recorder()
        let p = prompt(Script([open()]), defaults: defaults, recorded: recorder)
        p.consider(.shrinkFinished)
        p.consider(.reachedHistoryEnd)
        await p.waitForPending()
        #expect(p.pendingTrigger == .shrinkFinished)
        p.markRequested(.shrinkFinished)
        #expect(recorder.items == [.shrinkFinished])
    }

    @Test("An app that is not active makes no request")
    @MainActor func coordinatorInactive() async throws {
        let (defaults, cleanup) = try suite(); defer { cleanup() }
        let recorder = Recorder()
        let p = prompt(Script([open { $0.isAppActive = false }]), defaults: defaults, recorded: recorder)
        p.consider(.shrinkFinished)
        await p.waitForPending()
        #expect(p.pendingTrigger == nil)
        #expect(recorder.items.isEmpty)
    }

    @Test("The first check ignores a closing sheet; the check after the delay does not")
    @MainActor func firstCheckIgnoresSheet() async throws {
        let (defaults, cleanup) = try suite(); defer { cleanup() }
        let p = prompt(Script([open { $0.isSheetPresented = true }]), defaults: defaults, recorded: Recorder())
        p.consider(.binEmptied(bytesFreed: 500_000_000))
        await p.waitForPending()
        // The first read passed (sheet ignored), the second still saw the sheet: no request.
        #expect(p.pendingTrigger == nil)
    }

    @Test("A second markRequested for the same trigger records nothing")
    @MainActor func secondMarkRecordsNothing() async throws {
        let (defaults, cleanup) = try suite(); defer { cleanup() }
        let recorder = Recorder()
        let p = prompt(Script([open()]), defaults: defaults, recorded: recorder)
        p.consider(.shrinkFinished)
        await p.waitForPending()
        p.markRequested(.shrinkFinished)
        p.markRequested(.shrinkFinished)
        #expect(recorder.items == [.shrinkFinished])
    }

    @MainActor private final class Clock { var now = Date(timeIntervalSince1970: 1_000) }

    @Test("A pending request that no host handles is dropped after 5 seconds, and a new one can follow")
    @MainActor func unhandledPendingDropped() async throws {
        let (defaults, cleanup) = try suite(); defer { cleanup() }
        let clock = Clock()
        let p = ReviewPrompt(store: ReviewPromptStore(defaults: defaults), delay: .zero,
                             stateProvider: { _ in self.open() }, analytics: { _ in },
                             clock: { clock.now })
        p.consider(.shrinkFinished)
        await p.waitForPending()
        #expect(p.pendingTrigger == .shrinkFinished)
        // 4 s later: still pending, a second call changes nothing.
        clock.now = clock.now.addingTimeInterval(4)
        p.consider(.reachedHistoryEnd)
        await p.waitForPending()
        #expect(p.pendingTrigger == .shrinkFinished)
        // 6 s after it was set: dropped, and the new call can raise its own request.
        clock.now = clock.now.addingTimeInterval(2)
        p.consider(.reachedHistoryEnd)
        await p.waitForPending()
        #expect(p.pendingTrigger == .reachedHistoryEnd)
    }

    @Test("Fix 7a: isBusy is true while a fresh request waits, and false after 11 s or when the app is not in front")
    @MainActor func busyNeverForEver() async throws {
        let (defaults, cleanup) = try suite(); defer { cleanup() }
        let clock = Clock()
        var active = true
        let p = ReviewPrompt(store: ReviewPromptStore(defaults: defaults), delay: .zero,
                             stateProvider: { _ in var s = self.open(); s.isAppActive = active; return s },
                             analytics: { _ in }, clock: { clock.now })
        p.consider(.shrinkFinished)
        await p.waitForPending()
        #expect(p.pendingTrigger == .shrinkFinished)
        #expect(p.isBusy)
        active = false
        #expect(!p.isBusy)
        active = true
        clock.now = clock.now.addingTimeInterval(11)
        #expect(!p.isBusy)
    }

    @Test("Fix 7b: a refusal while a streak screen is up writes no date, no version and no analytics key, and the next trigger can ask")
    @MainActor func refusalKeepsTurn() async throws {
        let (defaults, cleanup) = try suite(); defer { cleanup() }
        let recorder = Recorder()
        var streakUp = true
        let p = ReviewPrompt(store: ReviewPromptStore(defaults: defaults), delay: .zero,
                             stateProvider: { _ in var s = self.open(); s.isStreakScreenUp = streakUp; return s },
                             analytics: { recorder.items.append($0) })
        p.consider(.shrinkFinished)
        await p.waitForPending()
        #expect(p.pendingTrigger == nil)
        #expect(recorder.items.isEmpty)
        #expect(ReviewPromptStore(defaults: defaults).lastRequestDate == nil)
        #expect(ReviewPromptStore(defaults: defaults).lastRequestVersion == nil)
        streakUp = false
        p.consider(.shrinkFinished)
        await p.waitForPending()
        #expect(p.pendingTrigger == .shrinkFinished)
    }
}
