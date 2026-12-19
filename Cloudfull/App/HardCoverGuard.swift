//
//  HardCoverGuard.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Combine
import UIKit
import os

/// The hard paywall cover is presented from the root view. A sheet or cover that a screen below it
/// presents (the bin, shrink, the album picker, the share sheet) blocks it. When the gate turns HARD,
/// `PermissionGateView` closes those first, then raises the cover, and checks again every second while
/// the gate stays HARD (a sheet can open or close later).
///
/// The guard never decides from a view controller's type name. It reads app state: while the paywall is
/// on screen (`Entitlements.paywallOnScreen`, set by `PaywallView`), or was raised in the last few
/// seconds (the cover is still presenting), it leaves the whole presented chain alone. That keeps the
/// paywall's own sheets and alerts, and Apple's purchase sheet, untouched.
@MainActor
enum HardCoverGuard {
    /// One shared one-second tick for every `PermissionGateView` body.
    static let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private static let logger = Logger(subsystem: "com.cloudfull.app", category: "HardCoverGuard")
    private static var loggedChain = false

    /// Every window of every connected scene.
    private static var roots: [UIViewController] {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .compactMap(\.rootViewController)
    }

    private static func chain(from root: UIViewController) -> [UIViewController] {
        var out: [UIViewController] = []
        var current: UIViewController? = root
        while let next = current?.presentedViewController {
            out.append(next)
            current = next
        }
        return out
    }

    /// True when something is presented over the app while the paywall is not on screen and was not
    /// raised moments ago.
    static func sheetBlocksCover(paywallOnScreen: Bool, paywallRaisedRecently: Bool) -> Bool {
        if paywallOnScreen || paywallRaisedRecently { return false }
        let blocking = roots.contains { !chain(from: $0).isEmpty }
        #if DEBUG
        if blocking, !loggedChain {
            loggedChain = true
            let names = roots.flatMap { chain(from: $0) }.map { String(describing: type(of: $0)) }
            logger.notice("sheet over the app, paywall not on screen: \(names.joined(separator: " > "), privacy: .public)")
        }
        #endif
        return blocking
    }

    /// Closes every sheet and cover over the app (every scene), with no animation, then calls `done`.
    static func closeSheets(_ done: @escaping () -> Void) {
        let presenting = roots.filter { $0.presentedViewController != nil }
        guard !presenting.isEmpty else { done(); return }
        let group = DispatchGroup()
        for root in presenting {
            group.enter()
            root.dismiss(animated: false) { group.leave() }
        }
        group.notify(queue: .main) { done() }
    }
}
