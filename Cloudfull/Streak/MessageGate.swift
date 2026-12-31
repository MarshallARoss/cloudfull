//
//  MessageGate.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Does a timer of ours do anything now? Only while the app is in front. (First line of `StreakHost.evaluate()` and of
/// the bin tip check.)
enum ForegroundRule {
    #if canImport(UIKit)
    static func mayRun(_ state: UIApplication.State) -> Bool { state == .active }
    @MainActor static var mayRunNow: Bool { mayRun(UIApplication.shared.applicationState) }
    #endif
}

/// When may the app show a message of its own (the streak message, the bin tip)? Only when nothing else asks for the
/// person's attention. If not, the message waits.
struct MessageGate: Equatable {
    var photosReadable = true
    var feedUp = true
    var onboardingUp = false
    var paywallUp = false
    /// The price that is up has a close button (`Entitlements.paywallCanClose`).
    var priceCanClose = false
    /// The price of path B is still due, or a hard price waits.
    var priceWaits = false
    /// The store read of a path B person is still open, so `priceWaits` may be a guess. The reminder waits.
    var storeReadOpen = false
    var accessReadSettled = true
    var sheetOpen = false
    var reminderCardUp = false
    var onSettingsTab = false
    /// A tip of path B is up (no streak message and no bin tip shows over one).
    var startTipUp = false
    /// The app is in front (`UIApplication.applicationState == .active`). A timer that fires in the background
    /// must use up nothing, because nobody sees it.
    var appActive = true
    /// The rating question is due or on its way (after a bin close). A streak message waits for it.
    var ratingDue = false

    /// The full screen, the pill and the bin tip. They all wait for the same things, a start tip included.
    var isClear: Bool {
        appActive && photosReadable && feedUp && !onboardingUp && !paywallUp && !priceWaits && accessReadSettled
            && !sheetOpen && !reminderCardUp && !onSettingsTab && !startTipUp && !ratingDue
    }

    /// A streak message. A start tip of path B blocks only the day 1 message. From day 2 on the message goes first and
    /// the tip hides while it is up (`StartTipBubble`) and comes back after it.
    func isClear(forMessage message: StreakMessage) -> Bool {
        var gate = self
        if case .pill(let day) = message, day <= 1 {} else { gate.startTipUp = false }
        return gate.isClear
    }

    /// Kept for the callers of the pill: the pill waits for the same things as the full screen.
    var isClearForPill: Bool { isClear }

    /// The rule for the reminder: can the person use the app now? (Not stuck at a hard price. A price that can be
    /// closed does not count, also on the last onboarding screen: the person can leave the app with it up.)
    var personCanUseApp: Bool { photosReadable && !priceWaits && (paywallUp ? priceCanClose : !onboardingUp) }
}

#if canImport(UIKit)

/// The access read of THIS return to the foreground. A streak message waits for it, so the price always comes first.
/// It ends when the read is done, or after the same 5 seconds the path B price waits (offline).
@MainActor
final class ForegroundAccessRead {
    static let shared = ForegroundAccessRead()
    static let limitSeconds: Double = 5

    private(set) var isPending = false
    private var token = 0

    /// A return to the foreground starts a read. Returns the token that its end must show.
    @discardableResult
    func begin() -> Int {
        token += 1
        isPending = true
        return token
    }

    /// The read ended (or the time ran out). An end of an older read does not end a newer one.
    func finish(_ ended: Int) {
        if ended == token { isPending = false }
    }

    /// Starts the read and its time limit. `read` is the access read itself.
    func track(limit: Double = ForegroundAccessRead.limitSeconds, _ read: @escaping () async -> Void) {
        let mine = begin()
        Task { @MainActor in
            await read()
            finish(mine)
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(limit))
            finish(mine)
        }
    }
}

extension MessageGate {
    /// What the price on screen says: is one up, and can it be closed?
    @MainActor
    mutating func readPrice(_ entitlements: Entitlements) {
        paywallUp = entitlements.paywallRequest != nil
        priceCanClose = entitlements.paywallCanClose
    }

    /// The access read of this open is done. `waitsForStoreRead` is set for everybody when the app leaves, and only
    /// path B reads the store for it: everybody else waits for `ForegroundAccessRead` alone.
    @MainActor
    static func accessReadSettled(firstReadDone: Bool, startPath: StartPathStore, returnReadPending: Bool) -> Bool {
        firstReadDone && !(startPath.isB && startPath.waitsForStoreRead) && !returnReadPending
    }

    /// Is the store read of this return still open for a path B person?
    @MainActor
    mutating func readStoreWait(_ startPath: StartPathStore) {
        storeReadOpen = startPath.isB && startPath.waitsForStoreRead
    }

    /// Only the facts of `personCanUseApp` and `storeReadOpen`, as they are now.
    @MainActor
    static func liveUsability() -> MessageGate {
        let entitlements = Entitlements.shared
        let startPath = StartPathStore.shared
        let library = PhotoLibraryService.shared
        var gate = MessageGate()
        gate.photosReadable = PhotosAccess(library.authStatus).canReadPhotos
        gate.onboardingUp = OnboardingFlowStore.shared.state.isPresented(photos: PhotosAccess(library.authStatus))
        gate.readPrice(entitlements)
        gate.readStoreWait(startPath)
        let locked = entitlements.plainGate == .hardPaywall
        gate.priceWaits = locked && (entitlements.gate == .hardPaywall || (startPath.isB && (startPath.priceIsDue || startPath.waitsForStoreRead)))
        return gate
    }

    /// The gate as the app is now.
    @MainActor
    static func live() -> MessageGate {
        let entitlements = Entitlements.shared
        let startPath = StartPathStore.shared
        var gate = liveUsability()
        gate.feedUp = !FeedHold.shared.isHeld
        gate.accessReadSettled = accessReadSettled(firstReadDone: entitlements.firstReadDone, startPath: startPath,
                                                   returnReadPending: ForegroundAccessRead.shared.isPending)
        gate.sheetOpen = HardCoverGuard.sheetIsOpen()
        gate.reminderCardUp = DailyReminder.shared.isAskVisible
        gate.onSettingsTab = AppModeStore.shared.mode == .settings
        gate.startTipUp = startPath.isB && !startPath.binEmptied
        gate.appActive = ForegroundRule.mayRunNow && !(StreakLaunch.waitsForReturn && startPath.departures == 0)
        gate.ratingDue = ReviewPrompt.shared.isBusy
        return gate
    }
}
#endif
