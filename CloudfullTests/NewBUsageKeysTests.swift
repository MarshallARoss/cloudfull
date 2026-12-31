//
//  NewBUsageKeysTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// The new analytics keys of new B (1.3.15): the exact names, the forward-only step of the tail, and the trail words.
@Suite("NewBUsageKeysTests", .serialized)
@MainActor
struct NewBUsageKeysTests {
    private func usage() -> Usage {
        let name = "NewBUsageKeysTests.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return Usage(defaults: d)
    }

    @Test("The exact key names of the new B counts and facts")
    func newUsageKeys() {
        let u = usage()
        u.startFreeTimeOver()
        u.startAfterBinOver()
        u.startNoBinHardPriceShown()
        u.startNoBinHardPriceShown()
        u.track(.laterStarted)
        u.track(.laterStage(.notifications))
        u.track(.laterResumed(.notifications))
        u.track(.laterResumed(.subscribe))
        u.track(.laterDone)
        u.notificationsTimePicked()
        u.startPathDecided(.b, source: "all")
        #expect(u.current.counts["start.freeTime.over"] == 1)
        #expect(u.current.counts["start.afterBin.over"] == 1)
        #expect(u.current.counts["start.noBin.hardPrice.shown"] == 2)
        #expect(u.current.counts["start.later.started"] == 1)
        #expect(u.current.counts["start.later.resumedAt.notifications"] == 1)
        #expect(u.current.counts["start.later.resumedAt.subscribe"] == 1)
        #expect(u.current.counts["start.later.done"] == 1)
        #expect(u.current.counts["onboarding.notifications.timePicked"] == 1)
        #expect(u.current.facts["start.later.stage"] == "done")
        #expect(u.current.facts["start.path"] == "B")
        #expect(u.current.facts["start.pathSource"] == "all")
        // The tail is not the old resume: its keys stay as they were.
        #expect(u.current.counts["onboarding.resumed"] == nil)
        #expect(u.current.counts["onboarding.resumedAt.notifications"] == nil)
    }

    @Test("The furthest step of the tail only moves forward, and every later session keeps it")
    func laterStageOnlyMovesForward() {
        let u = usage()
        #expect(LaterStage.allCases.map(\.rawValue) == ["notifications", "subscribe", "savings", "price", "done"])
        u.track(.laterStage(.notifications))
        #expect(u.installFact("start.later.stage") == "notifications")
        u.track(.laterStage(.savings))
        u.track(.laterStage(.subscribe))
        u.track(.laterStage(.notifications))
        #expect(u.installFact("start.later.stage") == "savings")
        #expect(u.current.facts["start.later.stage"] == "savings")
        u.track(.laterStage(.price))
        #expect(u.installFact("start.later.stage") == "price")
    }

    @Test("The trail words of the tail are later and later.<stage>")
    func laterTrailWords() {
        #expect(OnboardingTrail.word(for: .laterStarted) == "later")
        #expect(OnboardingTrail.word(for: .laterStage(.price)) == "later.price")
        #expect(OnboardingTrail.word(for: .laterResumed(.subscribe)) == "later.subscribe")
        #expect(OnboardingTrail.word(for: .laterDone) == "later.done")
        #expect(!OnboardingTrail.starts(with: .laterStarted))
        #expect(!OnboardingTrail.starts(with: .laterResumed(.notifications)))
    }

    @Test("A Settings replay counts no time pick")
    func replayCountsNoTimePick() {
        let u = usage()
        u.contextChanged(OnboardingUsageContext(screen: .notifications, isReplay: true, isReplayRun: true))
        u.notificationsTimePicked()
        #expect(u.current.counts["onboarding.notifications.timePicked"] == nil)
    }
}
