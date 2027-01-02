//
//  FeedHold.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import Combine

/// True while the feed is built but must not play or make sound, because the
/// onboarding is still on screen above it. `FeedView` reads it as one more
/// reason to suspend its pages (the same path the bin and the shrink sheet
/// use). It is separate from `OnboardingFlowStore` so the feed does not
/// redraw on every onboarding screen change.
@MainActor
final class FeedHold: ObservableObject {
    static let shared = FeedHold()
    @Published private(set) var isHeld = false

    func set(_ held: Bool) {
        if isHeld != held { isHeld = held }
    }
}


/// Tells the two feeds when they may start loading. A first-run onboarding
/// keeps it closed until the flow reaches the notifications stage, or in
/// new B until the videos are counted behind "Keep the best"
/// (`OnboardingFlowState.feedMayStart`); everywhere else it is open. The
/// feeds watch this small object, not the whole onboarding store, so a
/// spinner or a screen change does not redraw them.
@MainActor
final class FeedStartGate: ObservableObject {
    static let shared = FeedStartGate()
    @Published private(set) var isOpen: Bool
    init(isOpen: Bool = true) { self.isOpen = isOpen }
    func set(_ open: Bool) {
        guard isOpen != open else { return }
        #if DEBUG
        if open { DiagnosticsLog.shared.log("OnboardingTiming", "feed_gate_open") }
        #endif
        isOpen = open
    }
}

extension FeedHold {
    /// The bin, the album or the share sheet of the photo feed is up. Video pages pause themselves for the bin, and
    /// play on under the other two, so only the photo feed sets this.
    static var isPhotoSheetUp = false


    /// The price screen lies over the feed without suspending it, so it is asked for here.
    private static var isCovered: Bool {
        shared.isHeld || isPhotoSheetUp || StreakCover.shared.isUp || Entitlements.shared.paywallRequest != nil
    }

    /// Half a second with nothing over the feed. False when the page was left first.
    static func halfSecondInView() async -> Bool {
        while true {
            let wasClear = !isCovered
            try? await Task.sleep(nanoseconds: 500_000_000)
            if Task.isCancelled { return false }
            if wasClear, !isCovered { return true }
        }
    }
}
