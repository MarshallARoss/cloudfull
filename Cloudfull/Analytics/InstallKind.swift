//
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// Tells a new person from a person who comes back. Apple's first download date of this
/// Apple Account (`originalPurchaseDate`) is compared with the install time of this copy.
/// Only the word `new` or `back` is kept. The date itself, the transaction id and any hash of
/// them are never stored, sent or logged. The stores and the dates are injected, so a test
/// drives it without StoreKit.
enum InstallKind {
    /// The usage install fact that holds the word.
    static let key = "install.kind"

    /// A download and a first launch this close together are the same install.
    static let window: TimeInterval = 3600

    /// `new` when Apple's first download date is not before the install time (less one
    /// window), else `back`. nil when the answer is not known: not the App Store, not verified,
    /// or no date (a sandbox date is always 2013-08-01).
    static func word(for facts: AppTransactionFacts, installedAt: Date) -> String? {
        guard facts.environment == .production, facts.isVerified,
              let purchased = facts.originalPurchaseDate else { return nil }
        return purchased >= installedAt.addingTimeInterval(-window) ? "new" : "back"
    }

    /// The install time: the earlier of the first launch and the creation date of the Documents
    /// folder. A person can open the app days after the download. A missing date is skipped.
    static func installTime(firstLaunch: Date?, folderCreated: Date?) -> Date? {
        switch (firstLaunch, folderCreated) {
        case let (a?, b?): return min(a, b)
        case let (a?, nil): return a
        case let (nil, b?): return b
        case (nil, nil): return nil
        }
    }

    /// The creation date of the app's Documents folder, or nil.
    static func documentsCreated() -> Date? {
        guard let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
        return (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
    }

    /// Writes `install.kind` once per install. Does nothing when the fact exists, when the word
    /// is not known, or when no install time is known.
    static func note(_ facts: AppTransactionFacts,
                     firstLaunch: Date?,
                     folderCreated: Date?,
                     existing: (String) -> String?,
                     write: (String, String) -> Void) {
        guard existing(key) == nil,
              let installedAt = installTime(firstLaunch: firstLaunch, folderCreated: folderCreated),
              let word = word(for: facts, installedAt: installedAt) else { return }
        write(key, word)
    }

    /// The app's call: the live usage record and the real dates.
    @MainActor
    static func note(_ facts: AppTransactionFacts) {
        let usage = Usage.shared
        note(facts, firstLaunch: usage.installDate, folderCreated: documentsCreated(),
             existing: { usage.installFact($0) }, write: { usage.setInstallFact($0, $1) })
    }
}
