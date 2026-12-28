//
//  DailyReminderOnboardingTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// Screen 5 of the onboarding and the in-app ask card (`ReminderAskCard`):
/// `Enable notifications` silences the card for good, `Skip` leaves the card
/// logic as it was. Each test builds its own `DailyReminder` on throwaway defaults.
@Suite("DailyReminderOnboardingTests", .serialized)
@MainActor
struct DailyReminderOnboardingTests {

    private func throwawayDefaults() -> UserDefaults {
        let name = "DailyReminderOnboardingTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test("After Enable notifications the ask card never shows, and the stage survives a new instance")
    func enableSilencesTheCard() async throws {
        let defaults = throwawayDefaults()
        let reminder = DailyReminder(defaults: defaults)
        #expect(reminder.askStage == .never)
        reminder.markAskAnsweredByOnboarding()
        #expect(reminder.askStage == .done)
        #expect(reminder.isAskVisible == false)
        reminder.noteFirstDelete()
        #expect(reminder.askStage == .done)
        try await Task.sleep(for: .milliseconds(1300))
        #expect(reminder.isAskVisible == false, "the first-delete card never shows")
        reminder.noteDoneForToday()
        #expect(reminder.isAskVisible == false, "the done-for-today card never shows")
        let again = DailyReminder(defaults: defaults)
        #expect(again.askStage == .done)
        again.noteFirstDelete()
        again.noteDoneForToday()
        #expect(again.isAskVisible == false)
    }

    @Test("Path B: a delete during the tips asks nothing; the first delete after them asks")
    func waitsForTheTips() {
        var tipsAreUp = true
        let reminder = DailyReminder(defaults: throwawayDefaults(), tipsAreUp: { tipsAreUp })
        reminder.noteFirstDelete()
        #expect(reminder.askStage == .never)
        tipsAreUp = false
        reminder.noteFirstDelete()
        #expect(reminder.askStage == .askedOnce)
    }

    @Test("Skip changes nothing: the first delete shows the card, the done page is the second chance")
    func skipLeavesTheCardAsToday() async throws {
        let defaults = throwawayDefaults()
        let reminder = DailyReminder(defaults: defaults)
        // Skip makes no call at all. The ask stage is still `.never`.
        #expect(reminder.askStage == .never)
        reminder.noteFirstDelete()
        #expect(reminder.askStage == .askedOnce)
        #expect(reminder.isAskVisible == false, "the card waits 1200 ms")
        try await Task.sleep(for: .milliseconds(1400))
        #expect(reminder.isAskVisible == true)
        // A later launch on the same defaults: the done-for-today page asks once more.
        let later = DailyReminder(defaults: defaults)
        #expect(later.askStage == .askedOnce)
        later.noteDoneForToday()
        #expect(later.askStage == .done)
        #expect(later.isAskVisible == true)
    }
}
