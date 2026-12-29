//
//  ReferralInbox.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// The one place where the App Clip leaves a friend's code for the app: a value in the App Group.
/// Where the build has no App Group (an unsigned build, a fork) it keeps nothing and says nothing.
struct ReferralInbox {
    static let appGroup = "group.com.cloudfull.app"
    static let key = "referral.pendingCode"

    struct Entry: Equatable {
        let code: String
        /// When the code came in. A purchase made after this time still counts for the friend.
        let savedAt: Date
    }

    private let defaults: UserDefaults?

    init(defaults: UserDefaults?) {
        self.defaults = defaults
    }

    /// The App Group store.
    static var shared: ReferralInbox {
        guard FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) != nil else {
            return ReferralInbox(defaults: nil)
        }
        return ReferralInbox(defaults: UserDefaults(suiteName: appGroup))
    }

    /// Keeps a code (or the code of a link). The last one wins. False when nothing was kept.
    @discardableResult
    func save(code: String, at date: Date = Date()) -> Bool {
        guard let defaults, let code = ReferralCode.parse(code) else { return false }
        defaults.set(["code": code, "at": date.timeIntervalSince1970], forKey: Self.key)
        return true
    }

    /// The waiting code, and removes it.
    func take() -> Entry? {
        guard let defaults, let stored = defaults.object(forKey: Self.key) else { return nil }
        defaults.removeObject(forKey: Self.key)
        guard let value = stored as? [String: Any],
              let text = value["code"] as? String, let code = ReferralCode.parse(text),
              let at = value["at"] as? Double else { return nil }
        return Entry(code: code, savedAt: Date(timeIntervalSince1970: at))
    }
}
