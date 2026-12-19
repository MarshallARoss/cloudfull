//
//  HardCoverGuard.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import UIKit

/// The hard paywall cover is presented from the root view. A sheet or cover that a screen below it
/// presents (the bin, shrink, the album picker, the share sheet) blocks it. When the gate turns HARD,
/// `PermissionGateView` closes those first, then raises the cover, and checks again every second while
/// the gate stays HARD (a sheet can open or close later). Never touches the paywall's own sheets
/// (Manage Subscriptions) or Apple's purchase sheet: they sit above the paywall, or outside the app.
@MainActor
enum HardCoverGuard {
    private static var root: UIViewController? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .rootViewController
    }

    /// The presented chain from the root: sheet, cover, and whatever sits on them.
    private static func chain() -> [UIViewController] {
        var out: [UIViewController] = []
        var current = root
        while let next = current?.presentedViewController {
            out.append(next)
            current = next
        }
        return out
    }

    /// True when something is presented over the app and none of it is the paywall cover.
    static func sheetBlocksCover() -> Bool {
        let presented = chain()
        guard !presented.isEmpty else { return false }
        return !presented.contains { String(describing: type(of: $0)).contains("PaywallView") }
    }

    /// Closes every sheet and cover over the app, with no animation, then calls `done`.
    static func closeSheets(_ done: @escaping () -> Void) {
        guard let root, root.presentedViewController != nil else { done(); return }
        root.dismiss(animated: false, completion: done)
    }
}
