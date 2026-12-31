//
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Combine
import Foundation

/// The start of an install. It began as the A/B test of the first minutes (owner, 2026-12-27). From 1.3.15 every new
/// install gets B, in its new form ("new B").
///
/// A: the start as it was: the tutorial, then the price with no close button.
/// B: no tutorial. The same price screen has a close button. A tip arrow shows the swipe first, then one points at each
/// tool until the person used it, then at the filter, then at the bin. After the first Empty Bin the person sees what was
/// cleared, and then the price with no close button.
///
/// New B is B with another order: "Keep the best" comes right after Allow access, and there is no price until the first
/// Empty Bin. After it come the screens Notifications, Savings and the price with a close button (the "tail"); that
/// button stays for 48 hours after that price. A
/// person who never empties the bin gets the price with no close button 48 hours after the first feed. A B install from
/// 1.3.14 stays as it was ("old B").
///
/// An install that is older than 1.3.14 gets no letter: it sees path A.
enum StartPath: String {
    case a = "A", b = "B"
}

/// What path B points at.
enum StartTip: String, CaseIterable {
    case swipe, keep, share, shrink, delete, filter, bin, emptyBin

    /// The tips that show at the same time, after the first swipe. Keep has none (owner, 2026-12-30); its case stays
    /// for the word that old installs saved and for the count of the people who used Keep.
    static let tools: [StartTip] = [.share, .shrink, .delete]

    var text: String {
        switch self {
        case .swipe: return String(localized: "Swipe up to scroll")
        case .keep: return ""   // no bubble
        case .share: return String(localized: "Tap to share")
        case .shrink: return String(localized: "Tap to shrink")
        case .delete: return String(localized: "Tap to delete")
        case .filter: return String(localized: "Choose what you see")
        case .bin: return String(localized: "Your bin is full of stuff. Empty it")
        case .emptyBin: return String(localized: "Tap Empty Bin")
        }
    }

    /// False when there is no page to swipe to: a deck of one video and no end page. Only the "On this date" filter has
    /// an end page. A deck of one comes, for example, from Limited access with one shared video.
    static func canSwipe(deckCount: Int, hasEndPage: Bool) -> Bool {
        deckCount > 1 || hasEndPage
    }

    /// True when a drag from one page to another is the swipe the first tip asks for. The end page counts too: it is
    /// not in the deck, and under "On this date" with one video it is the only page a swipe can reach.
    static func dragIsASwipe(from: String, to: String, deck: [String], endPage: String) -> Bool {
        from != to && [from, to].allSatisfy { $0 == endPage || deck.contains($0) }
    }

    /// What a page says about Shrink, for the tips of the top row. `nil` = the page has no answer, so the top row waits
    /// for the next video.
    ///
    /// A video that is in the bin, kept or being shrunk cannot be shrunk now, but Shrink did not go away: the next video
    /// may show its tip. Without this the filter tip came up at the tap on Delete (owner, 2026-12-30). A feed with no
    /// other page has nothing to wait for.
    static func shrinkAnswer(canShrinkNow: Bool, isShrinkable: Bool, done: Set<StartTip>, canSwipe: Bool) -> Bool? {
        if !canShrinkNow, isShrinkable, canSwipe, !done.contains(.shrink) { return nil }
        return canShrinkNow
    }

    /// The tips on the video feed now. Pure, for the tests.
    ///
    /// The swipe comes first, alone. Then the three tools, all at once, and each one goes when it was used (also when
    /// that was before the first swipe). Shrink shows only on a video that can be shrunk; on any other video it does
    /// not hold up the next tip. Then the filter. Then the bin, which stays until the bin was emptied. With nothing in
    /// the bin there is nothing to empty, so Delete shows again.
    ///
    /// `canSwipe: false` is a feed with no page to swipe to: the tools come at once.
    ///
    /// `hasVideos: false` is the screen with no video ("No videos match"). Nobody can swipe or use a tool there, so
    /// the swipe and the tools do not hold up the filter and the bin.
    static func onFeed(done: Set<StartTip>, canShrinkHere: Bool, binCount: Int, hasVideos: Bool = true,
                       canSwipe: Bool = true) -> Set<StartTip> {
        if hasVideos {
            if canSwipe, !done.contains(.swipe) { return [.swipe] }
            let open = tools.filter { !done.contains($0) && ($0 != .shrink || canShrinkHere) }
            if !open.isEmpty { return Set(open) }
        }
        if !done.contains(.filter) { return [.filter] }
        if binCount > 0 { return [.bin] }
        return hasVideos ? [.delete] : []
    }
}

/// The letter of this install and how far a path B person is. Everything is saved on the phone.
@MainActor
final class StartPathStore: ObservableObject {
    static let shared = StartPathStore()

    /// `false` gives new installs no letter, so they see path A. It is NOT a way to "end the test" (every new install
    /// gets B). An install that has a letter keeps it, so nobody changes path in the middle.
    nonisolated static let testIsOn = true

    nonisolated static let newInstallKey = "start.newInstall.v1"
    nonisolated static let letterKey = "start.letter.v1"
    nonisolated static let doneKey = "start.tipsDone.v1"
    nonisolated static let emptiedKey = "start.binEmptied.v1"
    /// New B. A mark of its own, never "the letter is B": old B people have the letter too.
    nonisolated static let newBKey = "start.newB.v1"
    /// New B: when the first feed opened. With the bin never emptied, the 48 hours start here.
    nonisolated static let firstFeedKey = "start.firstFeedAt.v1"
    /// New B: the 48 hours ended, on the clock of the first feed or of the price behind the bin. Only ever goes from
    /// false to true.
    nonisolated static let freeTimeOverKey = "start.freeTimeOver.v1"
    /// New B: when the first price after the first Empty Bin was on screen. The 48 hours of its close button start here.
    nonisolated static let binPriceKey = "start.binPriceAt.v1"
    /// New B: how long each of the two clocks runs.
    nonisolated static let freeTime: TimeInterval = 48 * 3600
    /// DEBUG only: the word `newBKeep`, saved so a start from the icon stays new B.
    nonisolated static let debugPathKey = "debug.startPath.v1"
    /// DEBUG only: `-cloudfull-start-path=A`, `=B` (old B), `=newB` or `=newBKeep`. A Debug build has no letter without
    /// it, so every older test sees path A.
    nonisolated static let launchArgument = "-cloudfull-start-path="

    /// What the first Empty Bin freed, while the "You cleared" screen is up.
    struct Cleared: Equatable {
        let bytes: Int64
        let isEstimated: Bool
    }

    @Published private(set) var letter: StartPath?
    @Published private(set) var done: Set<StartTip> = []
    @Published private(set) var binEmptied = false
    @Published private(set) var cleared: Cleared?
    /// New B: a price has no close button any more: 48 hours after the price behind the bin, or 48 hours after the first
    /// feed with the bin never emptied.
    @Published private(set) var freeTimeOver = false
    /// New B. `begin` sets it together with the letter, so it is there before the first frame.
    private(set) var isNewB = false

    private let defaults: UserDefaults
    private let takesPart: Bool
    /// DEBUG only: the letter came from the launch argument, so this phone counts as a new install.
    private let isForced: Bool
    private let now: () -> Date
    /// The saved stage of the onboarding flow (`OnboardingFlowStore.stageKey`).
    private let savedStage: () -> String?
    /// The two ad events of new B. `AdEvents` sends each one once per install.
    private let adFirstItem: @MainActor () -> Void
    private let adFirstEmpty: @MainActor () -> Void
    private let usage: Usage?
    /// Set by the live `OnboardingFlowStore`: the first Empty Bin, and the moment the screens after it are due.
    var onFirstEmpty: (() -> Void)?
    var onTailDue: (() -> Void)?
    /// True from the tap on Empty Bin until the delete ended (also when the person cancels). Set by `TrashView`.
    var binIsEmptying = false

    /// The defaults of the parameters are the app. A test passes its own.
    init(defaults: UserDefaults = .standard,
         takesPart: Bool? = nil,
         debugLetter: StartPath? = nil,
         debugNewB: Bool = false,
         now: @escaping () -> Date = Date.init,
         savedStage: (() -> String?)? = nil,
         adFirstItem: @escaping @MainActor () -> Void = { AdEvents.shared.firstItemInBin() },
         adFirstEmpty: @escaping @MainActor () -> Void = { AdEvents.shared.firstEmptyBin() },
         usage: Usage? = .shared) {
        self.defaults = defaults
        self.now = now
        self.savedStage = savedStage ?? { defaults.string(forKey: OnboardingFlowStore.stageKey) }
        self.adFirstItem = adFirstItem
        self.adFirstEmpty = adFirstEmpty
        self.usage = usage
        #if DEBUG
        // An argument wins over the saved word.
        let word = ProcessInfo.processInfo.arguments
            .first { $0.hasPrefix(Self.launchArgument) }
            .map { String($0.dropFirst(Self.launchArgument.count)) }
            ?? defaults.string(forKey: Self.debugPathKey)
        let wordIsNewB = word == "newB" || word == "newBKeep"
        let forced: StartPath?
        let forcedNewB: Bool
        if debugNewB {
            (forced, forcedNewB) = (.b, true)
        } else if let debugLetter {
            (forced, forcedNewB) = (debugLetter, false)
        } else {
            forced = wordIsNewB ? .b : word.flatMap(StartPath.init(rawValue:))
            forcedNewB = wordIsNewB
        }
        self.takesPart = takesPart ?? false
        #else
        let forced: StartPath? = nil
        let forcedNewB = false
        self.takesPart = takesPart ?? (Self.testIsOn && StoreProducts.isOfficialBuild)
        #endif
        isForced = forced != nil
        letter = forced ?? defaults.string(forKey: Self.letterKey).flatMap(StartPath.init(rawValue:))
        isNewB = forced != nil ? forcedNewB : defaults.bool(forKey: Self.newBKey)
        done = Set((defaults.stringArray(forKey: Self.doneKey) ?? []).compactMap(StartTip.init(rawValue:)))
        binEmptied = defaults.bool(forKey: Self.emptiedKey)
        freeTimeOver = defaults.bool(forKey: Self.freeTimeOverKey)
        decideFreeTime()
    }

    // MARK: The letter

    /// Called once per launch, before the first screen. A new install gets B at once: no network, no wait. So does an
    /// install that began with 1.3.14 and stopped before it had a letter.
    func begin(isNewInstall: Bool, savedStage: OnboardingStage?) {
        // Saved for every new install, also when the letters are off: the filter of the first open needs it.
        if isNewInstall { defaults.set(true, forKey: Self.newInstallKey) }
        guard takesPart, letter == nil, defaults.bool(forKey: Self.newInstallKey) else { return }
        guard savedStage == nil || savedStage == .photos || savedStage == .walkthrough else { return }
        // The mark first, then the letter: a letter with no mark would be old B.
        defaults.set(true, forKey: Self.newBKey)
        isNewB = true
        assign(.b, source: "all")
    }

    /// The letter at the moment the flow needs it. No letter is path A.
    func letterNow() -> StartPath { letter ?? .a }

    private func assign(_ new: StartPath, source: String) {
        letter = new
        defaults.set(new.rawValue, forKey: Self.letterKey)
        usage?.startPathDecided(new, source: source)
    }

    /// True for an install that began with a version that has the start test.
    var isNewInstall: Bool { isForced || defaults.bool(forKey: Self.newInstallKey) }

    // MARK: Path B

    var isB: Bool { letter == .b }

    /// True from a start or a return from the background until a price screen came up.
    private var openHadNoPrice = true
    /// The price that can close comes once per open. Old B: at every open. New B: only after the screens behind the
    /// first Empty Bin (owner, 2026-12-30), so before that no open has a price.
    var priceIsDue: Bool {
        openHadNoPrice && (!isNewB || (binEmptied && savedStage() == OnboardingStage.done.rawValue))
    }
    /// From the moment the app leaves until the store was read after the return. A plan that came in the meantime (an
    /// approved Ask to Buy, an offer code, another device) must not meet the price, not even for a moment.
    private(set) var waitsForStoreRead = false
    /// Counts the times the app left, so a late answer from an earlier return opens nothing.
    private(set) var departures = 0
    func appWentToBackground() {
        openHadNoPrice = true
        waitsForStoreRead = true
        departures += 1
    }
    /// The store was read after the return (or the read took too long). Only the FIRST answer of a return counts, so
    /// the 5 second limit decides nothing in the middle of the use.
    func storeWasRead(after departure: Int) {
        guard departure == departures, waitsForStoreRead else { return }
        waitsForStoreRead = false
        decideFreeTime()
    }
    func priceIsDueAgain() { openHadNoPrice = true }
    func priceCameUp() { openHadNoPrice = false }

    /// New B: ends the 48 hours. Runs once per open: at the end of `init` (a cold start) and at the store read of a
    /// return, so a plan that came while the app was away is known first. Never from `gate`, never from a ticker: the
    /// close button must not go away in the middle of the use.
    private func decideFreeTime() {
        guard isNewB, !freeTimeOver, !binIsEmptying else { return }
        // The clock that runs: after the first Empty Bin the one of its price, before it the one of the first feed.
        let key = binEmptied ? Self.binPriceKey : Self.firstFeedKey
        guard let start = defaults.object(forKey: key) as? Date else {
            // No price behind the bin showed yet: that clock did not start. Before the bin, repairs a missing date.
            if !binEmptied, savedStage() == OnboardingStage.feed.rawValue { defaults.set(now(), forKey: key) }
            return
        }
        // The clock was ahead that day: the 48 hours start again now.
        guard start <= now() else { defaults.set(now(), forKey: key); return }
        guard now().timeIntervalSince(start) >= Self.freeTime else { return }
        freeTimeOver = true
        defaults.set(true, forKey: Self.freeTimeOverKey)
        if binEmptied { usage?.startAfterBinOver() } else { usage?.startFreeTimeOver() }
    }

    /// New B, the end of the first part: the feed opens. The 48 hours start, and this open does not show a price.
    func firstFeedOpened() {
        guard isNewB else { return }
        if defaults.object(forKey: Self.firstFeedKey) == nil { defaults.set(now(), forKey: Self.firstFeedKey) }
        priceCameUp()
    }

    /// The bin sheet is on screen. Without it nobody can press Continue on "You cleared".
    var binSheetIsUp = false

    /// New B: the bin was emptied and the screens after it did not start yet. Not a saved flag of its own: the first
    /// Empty Bin saves `emptiedKey`, and that one write makes the tail owed.
    var tailIsOwed: Bool { isNewB && binEmptied && savedStage() == OnboardingStage.feed.rawValue }

    /// True while a person who never had a plan can close the price screen and use every tool. `Entitlements.gate`
    /// reads it. Old B: before the first Empty Bin, and while the "You cleared" screen is up. New B: the 48 hours of the
    /// clock that runs, and always from the first Empty Bin until the tail started, so no price can come before it.
    var holdsHardPrice: Bool {
        guard isB else { return false }
        if cleared != nil { return true }
        guard isNewB else { return !binEmptied }
        return tailIsOwed || !freeTimeOver
    }

    /// For the in-app reminder card only. Not the same question as the hold: after 48 hours the hold ends, but a
    /// person with a plan must still not get the card before the Notifications screen of the tail.
    var tipsAreUp: Bool { isB && (!binEmptied || cleared != nil || tailIsOwed) }

    /// The tips on the video feed for the page on screen. None on path A, and none after the first Empty Bin.
    func tips(canShrinkHere: Bool, binCount: Int, hasVideos: Bool = true, canSwipe: Bool = true) -> Set<StartTip> {
        guard isB, !binEmptied else { return [] }
        return StartTip.onFeed(done: done, canShrinkHere: canShrinkHere, binCount: binCount, hasVideos: hasVideos,
                               canSwipe: canSwipe)
    }

    /// The tip on the Empty Bin button. It waits until the bin was emptied.
    var showsEmptyBinTip: Bool { isB && !binEmptied }

    /// The person used the tool, so its tip goes.
    func did(_ tip: StartTip) {
        guard isB, !binEmptied, !done.contains(tip) else { return }
        done.insert(tip)
        defaults.set(done.map(\.rawValue).sorted(), forKey: Self.doneKey)
        usage?.startTipDone(tip)
    }

    /// The filter menu closed, with or without a choice. `openedAtTip`: the filter tip was up when it opened. An
    /// earlier opening, while other tips are up, does not use up the filter tip.
    func filterMenuClosed(openedAtTip: Bool) {
        if openedAtTip { did(.filter) }
    }

    /// The first Empty Bin on path B. Returns true when the "You cleared" screen must show. The end is saved at once,
    /// so an old B person who closes the app on that screen meets the price at the next launch.
    @discardableResult
    func binWasEmptied(bytes: Int64, isEstimated: Bool) -> Bool {
        guard isB, !binEmptied else { return false }
        did(.emptyBin)
        cleared = Cleared(bytes: bytes, isEstimated: isEstimated)   // before `binEmptied`: the price must not flash up
        binEmptied = true
        defaults.set(true, forKey: Self.emptiedKey)
        usage?.startClearedShown()
        if isNewB {
            adFirstEmpty()
            onFirstEmpty?()
        }
        return true
    }

    /// New B: an item was put in the bin.
    func itemWasQueued() {
        if isNewB { adFirstItem() }
    }

    /// New B: a price is on screen. The first one after the first Empty Bin starts the 48 hours of its close button.
    func priceAppeared() {
        guard isNewB, binEmptied, defaults.object(forKey: Self.binPriceKey) == nil else { return }
        defaults.set(now(), forKey: Self.binPriceKey)
    }

    /// New B: the price with no close button is on screen because the 48 hours ended.
    func hardPriceAppeared() {
        guard isNewB, freeTimeOver, !binEmptied else { return }
        usage?.startNoBinHardPriceShown()
    }

    /// Continue on "You cleared" (or its sheet went away). Old B: the price with no close button may come now. New B:
    /// the tail starts, and the hold stays until it did.
    func clearedClosed() {
        guard cleared != nil else { return }
        cleared = nil
        usage?.startClearedClosed()
        if isNewB { onTailDue?() }   // same turn: the tail is up before SwiftUI reads the gate
    }
}
