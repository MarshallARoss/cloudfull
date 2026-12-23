//
//  WalkthroughTypes.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// The six steps of the onboarding walk-through (Keep, then Share), plus the
/// end marker.
enum WalkthroughStep: String, CaseIterable, Sendable {
    case delete, shrink, emptyBin, photosSettings, keep, share, end

    /// The pill words, exactly as the owner wrote them. `end` shows the
    /// last pill again, so it returns the same words as `share`.
    var pillWords: String {
        switch self {
        case .delete: return String(localized: "to add to trash")
        case .shrink: return String(localized: "to shrink")
        case .emptyBin: return String(localized: "Empty trash to clear storage")
        case .photosSettings: return String(localized: "Photos and Settings")
        case .keep: return String(localized: "to keep")
        case .share, .end: return String(localized: "to share")
        }
    }

    /// SF Symbol names for the pill icons. The keep step has no SF Symbol:
    /// it returns an empty list and `usesCloudIcon` is true (the view draws
    /// `KeepCloudGlyph`).
    var pillIcons: [String] {
        switch self {
        case .delete: return ["trash"]
        case .shrink: return ["arrow.down.right.and.arrow.up.left"]
        case .emptyBin: return ["archivebox.fill"]
        case .photosSettings: return ["photo.on.rectangle", "gearshape"]
        case .share, .end: return ["arrowshape.turn.up.right"]
        case .keep: return []
        }
    }

    /// True when the pill icon is the Keep cloud, not an SF Symbol.
    var usesCloudIcon: Bool { self == .keep }
}

/// What the walk-through view tells the onboarding flow.
enum WalkthroughReport: Equatable, Sendable {
    case started(firstFrameMs: Int)
    case stepReached(WalkthroughStep)
    case tapDuringPlay(WalkthroughStep)
    /// The real share sheet appeared (K30).
    case shareOpened
    /// The real share sheet closed or finished on a target (K31).
    case shareFinished(Usage.ShareTarget)
    case mediaFailed
    /// `linkVisible`: the "Share with a friend" link is on screen (3 videos).
    case ended(secondsFromFirstFrame: Int, linkVisible: Bool = true)
    /// The demo started again at video 1 after the app came back.
    case restarted
    /// At the 3 s deadline video 1 has no frame and no poster (an
    /// iCloud-only library with no network): the flow skips the walk-through.
    case unplayable
    /// VoiceOver is running: `Continue` shows from the start. Not an end:
    /// no K1 `end`, no F7, no ad event.
    case continueAvailable
    /// The person tapped Skip before the end. `secondsFromFirstFrame` is nil
    /// when no frame had played yet.
    case skipped(secondsFromFirstFrame: Int?)
    /// The person tapped "Share with a friend" after the end.
    case shareLinkTapped
}

/// How many videos the library holds, in the buckets the analytics use.
enum VideosFound: String, Sendable {
    case zero = "0"
    case one = "1"
    case two = "2"
    case threePlus = "3plus"

    init(count: Int) {
        switch count {
        case ..<1: self = .zero
        case 1: self = .one
        case 2: self = .two
        default: self = .threePlus
        }
    }
}
