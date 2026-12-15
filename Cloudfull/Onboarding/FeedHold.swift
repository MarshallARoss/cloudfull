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
