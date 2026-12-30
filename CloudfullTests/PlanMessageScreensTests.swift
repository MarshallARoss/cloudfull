//
//  PlanMessageScreensTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import Testing
@testable import Cloudfull

/// The screens of the plan messages: the consent line in the onboarding, who counts as "no plan", and the price
/// screen that a tap opens.
@Suite("PlanMessageScreensTests", .serialized)
@MainActor
struct PlanMessageScreensTests {

    private func freshDefaults() -> UserDefaults {
        let name = "PlanMessageScreensTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func entitlements(_ access: String, pathBHolds: Bool = false, defaults: UserDefaults? = nil) async -> Entitlements {
        let e = Entitlements(source: FakeStoreFactsSource(), defaults: defaults ?? freshDefaults(), isOnline: { true },
                             launchArguments: ["-cloudfull-access=\(access)"], startPathHolds: { pathBHolds })
        await e.refresh()
        return e
    }

    // MARK: Who

    @Test("No plan ever: eligible, on both paths of the start test", arguments: [true, false])
    func neverPaidIsEligible(pathBHolds: Bool) async {
        let e = await entitlements("none", pathBHolds: pathBHolds)
        guard case .eligible = e.planMessageState else {
            Issue.record("\(e.planMessageState)")
            return
        }
        #expect(e.neverHadPlan)
    }

    @Test("A plan now or before is not eligible", arguments: ["legacy", "lifetime", "monthly", "trial", "lapsed"])
    func plansAreNotEligible(access: String) async {
        let e = await entitlements(access)
        #expect(e.planMessageState == .notEligible)
        #expect(!e.neverHadPlan)
    }

    @Test("A plan seen on this phone before is not eligible")
    func hadPlan() async {
        let defaults = freshDefaults()
        defaults.set(true, forKey: Entitlements.hadPlanKey)
        let e = await entitlements("none", defaults: defaults)
        #expect(e.planMessageState == .notEligible)
    }

    // MARK: The price screen of a tap

    @Test("Path B before Empty Bin: the tapped price keeps its close button and no second price comes",
          arguments: [Entitlements.PaywallSource.planTrial, .planMonth])
    func pathBKeepsClose(source: Entitlements.PaywallSource) async {
        let e = await entitlements("none", pathBHolds: true)
        e.raisePlanPrice(source, canPresent: true)
        #expect(e.paywallRequest == source)
        #expect(e.paywallCanClose)
        e.raiseEachOpenPrice(canPresent: true)
        #expect(e.paywallRequest == source)
    }

    @Test("Path A: the tapped price has no close button, and the hard cover does not replace it")
    func pathAHasNoClose() async {
        let e = await entitlements("none")
        e.raisePlanPrice(.planTrial, canPresent: true)
        e.enforceHardGate(canPresent: true)
        #expect(e.paywallRequest == .planTrial)
        #expect(!e.paywallCanClose)
    }

    @Test("A price that is up already is not replaced")
    func noSecondPrice() async {
        let e = await entitlements("none")
        e.enforceHardGate(canPresent: true)
        e.raisePlanPrice(.planMonth, canPresent: true)
        #expect(e.paywallRequest == .hardGate)
    }

    @Test("No price for a person with a plan, or with no screen to show it on")
    func noPrice() async {
        let paid = await entitlements("lifetime")
        paid.raisePlanPrice(.planTrial, canPresent: true)
        #expect(paid.paywallRequest == nil)
        let hidden = await entitlements("none")
        hidden.raisePlanPrice(.planTrial, canPresent: false)
        #expect(hidden.paywallRequest == nil)
    }

    @Test("The visit counts once, when the price appears")
    func countedOnAppear() async {
        let e = await entitlements("none")
        let key = "paywall.shown.planMonth"
        let before = Usage.shared.current.counts[key] ?? 0
        e.raisePlanPrice(.planMonth, canPresent: true)
        #expect(Usage.shared.current.counts[key] ?? 0 == before)
        e.paywallAppeared()
        e.paywallAppeared()
        #expect(Usage.shared.current.counts[key] ?? 0 == before + 1)
    }

    // MARK: The consent line

    /// A replay from Settings up to the screen after Allow access.
    private func replayState(notifications: NotificationAnswer, answered: Bool) -> OnboardingFlowState {
        var s = OnboardingFlowState(stage: .done, photos: .full, notifications: notifications, testShortcut: false)
        s.planLineAnswered = answered
        _ = OnboardingFlow.reduce(&s, .replayRequested)
        _ = OnboardingFlow.reduce(&s, .videosCounted(0))
        for _ in 0..<4 {
            guard let screen = s.screen else { break }
            _ = OnboardingFlow.reduce(&s, .tapped(.continue, on: screen))
            _ = OnboardingFlow.reduce(&s, .slideFinished(s.screen))
        }
        return s
    }

    @Test("A replay shows the screen once to a person who allowed notifications and never answered the line")
    func replayAsksOnce() {
        var asked = replayState(notifications: .allowed, answered: false)
        #expect(asked.screen == .notifications)
        let effects = OnboardingFlow.reduce(&asked, .tapped(.enableNotifications, on: .notifications))
        #expect(effects.contains(.requestNotifications))
        #expect(replayState(notifications: .allowed, answered: true).screen == .subscribe)
    }

    private final class FakeConsent: OnboardingPlanConsent {
        var answered = false
        var sources: [PlanReminder.ConsentSource] = []
        var skips = 0
        func consent(from source: PlanReminder.ConsentSource) { sources.append(source); answered = true }
        func skipped() { skips += 1; answered = true }
    }

    private struct Reminder: OnboardingReminder {
        let grants: Bool
        func markAskAnsweredByOnboarding() {}
        func enable() async -> Bool { grants }
    }

    /// The first run on the Notifications screen.
    private func flow(_ consent: FakeConsent, grants: Bool) -> OnboardingFlowStore {
        let defaults = freshDefaults()
        defaults.set(OnboardingStage.notifications.rawValue, forKey: OnboardingFlowStore.stageKey)
        let store = OnboardingFlowStore(
            defaults: defaults, analytics: NoOpOnboardingAnalytics(),
            inputs: .init(photos: .full, unlock: .locked, testShortcut: false, stageOverride: nil),
            reminder: Reminder(grants: grants), planConsent: consent, hold: FeedHold(), holdReleaseDelay: .zero)
        store.send(.notificationsKnown(.undecided))
        store.send(.slideFinished(store.state.screen))
        return store
    }

    @Test("Enable with permission is consent; a denied box is not", arguments: [true, false])
    func enableIsConsent(grants: Bool) async throws {
        let consent = FakeConsent()
        let store = flow(consent, grants: grants)
        store.send(.tapped(.enableNotifications, on: .notifications))
        for _ in 0..<100 where !consent.answered { try await Task.sleep(for: .milliseconds(10)) }
        #expect(consent.sources == (grants ? [.onboarding] : []))
        #expect(consent.skips == (grants ? 0 : 1))
    }

    @Test("Skip answers the line with no consent")
    func skipIsNoConsent() {
        let consent = FakeConsent()
        let store = flow(consent, grants: true)
        store.send(.tapped(.skip, on: .notifications))
        #expect(consent.skips == 1)
        #expect(consent.sources.isEmpty)
    }

    @Test("The consent line breaks between its two sentences")
    func twoEvenLines() {
        let text = "We also tell you about free offers. You can turn this off in Settings."
        #expect(MessageMeBody.balanced(text) == "We also tell you about free offers.\nYou can turn this off in Settings.")
    }
}
