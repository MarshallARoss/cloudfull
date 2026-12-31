//
//  EarlyPlanSize.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// Reads the library size once per install for the plan-size ad events and for the person's one-time price (1.3.15,
/// `SavingsPlanPrice`), for people who never open the bin and never meet the savings path. It waits until the feed is up and quiet, runs at low priority with one worker, and
/// pauses while the person scrolls. `PermissionGateView` calls `tick` once a second.
@MainActor
final class EarlyPlanSize {
    /// What `tick` needs to know now.
    struct Conditions: Equatable {
        /// No finished estimate was handed over yet to the ad events (`AdEvents.wantsPlanSize`), or a person with no
        /// plan has no saved plan word yet.
        var wantsPlanSize: Bool
        /// The app is in front with full Photos access, the first deck is dealt, and nothing is on top of the feed or
        /// reads the library for a screen.
        var allowed: Bool
        var isScrolling: Bool
    }

    /// How long `allowed` must hold in a row before the run starts.
    static let quietSeconds: TimeInterval = 10

    private var allowedSince: Date?
    private(set) var started = false
    /// One hand-over, one failure, or nothing left to read: nothing more happens in this process.
    private(set) var ended = false
    private let start: () -> Void
    private let setMayRun: (Bool) -> Void
    private let isRunning: () -> Bool

    init(start: @escaping () -> Void, setMayRun: @escaping (Bool) -> Void, isRunning: @escaping () -> Bool) {
        self.start = start
        self.setMayRun = setMayRun
        self.isRunning = isRunning
    }

    convenience init(nextPlan: NextPlanStore) {
        self.init(start: { nextPlan.startEarlyEstimate() }, setMayRun: { nextPlan.setEarlyMayRun($0) },
                  isRunning: { nextPlan.isEstimating })
    }

    func tick(_ now: Conditions, at time: Date = Date()) {
        guard !ended else { return }
        if started {
            // The run ended (handed over, failed or cancelled), or nothing wants it any more.
            if !isRunning() || !now.wantsPlanSize {
                ended = true
                setMayRun(false)
                return
            }
            setMayRun(now.allowed && !now.isScrolling)
            return
        }
        // The ad launch decision can come after the first ticks, so this does not end anything.
        guard now.wantsPlanSize, now.allowed else {
            allowedSince = nil
            return
        }
        let since = allowedSince ?? time
        allowedSince = since
        guard time.timeIntervalSince(since) >= Self.quietSeconds else { return }
        started = true
        setMayRun(!now.isScrolling)
        start()
        if !isRunning() { ended = true }   // a fresh answer was there: handed over with no run
    }
}
