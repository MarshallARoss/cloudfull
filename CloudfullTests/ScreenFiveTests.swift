//
//  ScreenFiveTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// Screen 5 with the time wheel (1.3.15): where the wheel starts, when the buttons come, what they save, and the words.
@Suite("ScreenFiveTests", .serialized)
@MainActor
struct ScreenFiveTests {

    private func defaults() -> UserDefaults {
        let name = "ScreenFiveTests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    private func clock(_ date: Date) -> [Int] {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return [parts.hour ?? -1, parts.minute ?? -1]
    }

    @Test("screen5Wheel: 9:00 at first, moved after any move, counted once; both buttons save the time, no reminder by itself")
    func screen5Wheel() {
        var counted = 0
        var wheel = ReminderWheel()
        #expect(clock(wheel.time) == [9, 0], "not the saved 9:02")
        #expect(!wheel.moved, "no button before a move")

        // A drag that lands on 9:00 again is a move.
        wheel.move(counted: { counted += 1 })
        #expect(wheel.moved && counted == 1)
        #expect(clock(wheel.time) == [9, 0])

        let picked = Calendar.current.date(from: DateComponents(hour: 20, minute: 30))!
        wheel.move(to: picked, counted: { counted += 1 })
        #expect(wheel.moved && counted == 1, "counted once per showing")

        for button in [OnboardingButton.skip, .enableNotifications] {
            let d = defaults()
            let reminder = DailyReminder(defaults: d)
            var pressed: [OnboardingButton] = []
            wheel.press(button, reminder: reminder) { pressed.append($0) }
            #expect(pressed == [button])
            #expect(clock(reminder.time) == [20, 30])
            #expect(clock(DailyReminder(defaults: d).time) == [20, 30], "\(button): the time is saved")
            // Only the flow turns the reminder on, and only for Enable notifications.
            #expect(!reminder.isEnabled)
        }

        // A new showing starts at 9:00 with no buttons again.
        #expect(!ReminderWheel().moved)
        #expect(clock(ReminderWheel().time) == [9, 0])
    }

    @Test("A wheel that sets a time first is moved and counted too")
    func wheelValueIsAMove() {
        var counted = 0
        var wheel = ReminderWheel()
        wheel.move(to: Calendar.current.date(from: DateComponents(hour: 7, minute: 15))!, counted: { counted += 1 })
        #expect(wheel.moved && counted == 1)
        #expect(clock(wheel.time) == [7, 15])
    }

    @Test("A time changed after a press is saved with no second press, and the reminder stays off")
    func moveAfterAPressIsSaved() {
        let d = defaults()
        let reminder = DailyReminder(defaults: d)
        var wheel = ReminderWheel()
        let evening = Calendar.current.date(from: DateComponents(hour: 20, minute: 0))!
        let morning = Calendar.current.date(from: DateComponents(hour: 7, minute: 0))!

        wheel.move(to: evening, reminder: reminder, counted: {})
        #expect(clock(reminder.time) == [9, 2], "a move before a press saves nothing")

        wheel.press(.enableNotifications, reminder: reminder) { _ in }
        wheel.notePress()
        wheel.move(to: morning, reminder: reminder, counted: {})
        #expect(clock(reminder.time) == [7, 0])
        #expect(clock(DailyReminder(defaults: d).time) == [7, 0])
        #expect(!reminder.isEnabled)
    }

    @Test("The words of screen 5 and the bin tip have a comment and all ten languages; the number stays a placeholder")
    func words() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Cloudfull/Localizable.xcstrings")
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: Any])
        let keys = [
            "Set a daily notification to sort what you shot on this date.",
            "Set a daily notification to sort\nwhat you shot on this date.",
            "Pick a reminder time",
            "People with a daily reminder clean %lldx more storage and pay less for iCloud.",
            "People with a daily reminder\nclean %lldx more storage and\npay less for iCloud.",
            "I like overpaying. Skip",
            "Your bin is full of stuff. Empty it",
        ]
        for key in keys {
            let entry = try #require(strings[key] as? [String: Any], "missing key \(key)")
            #expect((entry["comment"] as? String)?.isEmpty == false, "\(key): no comment")
            let localizations = try #require(entry["localizations"] as? [String: Any])
            for language in ["de", "es", "es-419", "fr", "it", "ja", "ko", "pt-BR", "zh-Hans", "zh-Hant"] {
                let unit = (localizations[language] as? [String: Any])?["stringUnit"] as? [String: Any]
                let value = try #require(unit?["value"] as? String, "\(key): no \(language)")
                #expect(!value.isEmpty)
                #expect(value.contains("%lld") == key.contains("%lld"), "\(key) \(language): the number")
                if key.contains("iCloud") { #expect(value.contains("iCloud"), "\(language): iCloud must stay") }
            }
        }
        for old in ["I like overpaying", "Tap to keep", "Your bin is full of stuff. Tap it", "Cloudfull can save you **%@ a year**"] {
            #expect(strings[old] == nil, "\(old) is still there")
        }
        #expect(DailyCleanUpScreen.cleanTimes == 10)
    }
}
