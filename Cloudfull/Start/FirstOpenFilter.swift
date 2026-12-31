//
//  FirstOpenFilter.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// The first open of a new install, on both paths: Random and Shrinkable. A library with only a few videos that
/// can be shrunk starts with no filter.
enum FirstOpenFilter {
    /// The smallest number of shrinkable videos that turns the filter on.
    static let minimum = 10

    /// `mayApply` is asked after the library read: false (the feed already opened) leaves the filter as it is, so the
    /// first video never changes under the finger.
    @MainActor
    static func apply(mayApply: @MainActor () -> Bool = { true }) async {
        // Only a new install, and only once: a second start of the onboarding must not write over the first answer.
        guard StartPathStore.shared.isNewInstall, Usage.shared.installFact("start.firstFilter") == nil else { return }
        let enough = await PhotoLibraryService.hasShrinkableVideos(atLeast: minimum)
        var applied = false
        if enough, mayApply() { applied = FeedOptionsStore.shared.applyFirstOpenShrinkable() }
        Usage.shared.startFirstFilter(shrinkable: applied)
    }
}
