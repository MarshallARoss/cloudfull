//
//  ReferralDebugPrice.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

#if DEBUG
import SwiftUI

/// The referral screens that sit on the price screen or in Settings, with fixed data: no server, no analytics.
/// For the debug argument `-cloudfull-referral=<screen number>` and for pictures.
enum ReferralDebugPrice {
    /// The screen with this number of the design, or nil when this file does not draw it.
    @MainActor
    static func view(for screen: Int) -> AnyView? {
        nil
    }
}
#endif
