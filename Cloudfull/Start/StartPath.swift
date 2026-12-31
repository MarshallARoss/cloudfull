//
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import CryptoKit
import Foundation
import StoreKit

/// The A/B test of the first minutes (owner, 2026-12-27). Every new install gets one letter, once.
///
/// A: the start as it was: the tutorial, then the price with no close button.
/// B: no tutorial. The same price screen has a close button. A tip arrow shows the swipe first, then one points at each
/// tool until the person used it, then at the filter, then at the bin. After the first Empty Bin the person sees what was cleared, and then the
/// price with no close button.
///
/// An install that is older than this build gets no letter: it sees path A and is not in the test.
enum StartPath: String {
    case a = "A", b = "B"

    /// The letter for Apple's number of this download (`AppTransaction.appTransactionID`). Apple gives one number
    /// per Apple Account and app, so a person who deletes the app and gets it again keeps the letter.
    static func letter(forAppTransactionID id: String) -> StartPath {
        let digest = Array(SHA256.hash(data: Data("cloudfull.start.1|\(id)".utf8)))
        return digest[0] % 2 == 0 ? .a : .b
    }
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

    /// The one switch of the test. `false`: no new install gets a letter and sees path A. An install that has a letter
    /// keeps it, so nobody changes path in the middle.
    nonisolated static let testIsOn = true

    nonisolated static let newInstallKey = "start.newInstall.v1"
    nonisolated static let letterKey = "start.letter.v1"
    nonisolated static let doneKey = "start.tipsDone.v1"
    nonisolated static let emptiedKey = "start.binEmptied.v1"
    /// DEBUG only: `-cloudfull-start-path=A` or `=B`. A Debug build has no letter without it, so every older test
    /// sees path A.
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

    private let defaults: UserDefaults
    private let takesPart: Bool
    /// DEBUG only: the letter came from the launch argument, so this phone counts as a new install.
    private let isForced: Bool
    private let readID: () async -> String?
    private let coin: () -> Bool
    private let usage: Usage?
    private var reading: Task<Void, Never>?

    /// The defaults of the parameters are the app. A test passes its own.
    init(defaults: UserDefaults = .standard,
         takesPart: Bool? = nil,
         debugLetter: StartPath? = nil,
         readID: (() async -> String?)? = nil,
         coin: @escaping () -> Bool = { Bool.random() },
         usage: Usage? = .shared) {
        self.defaults = defaults
        self.readID = readID ?? { await StartPathStore.appleNumber() }
        self.coin = coin
        self.usage = usage
        #if DEBUG
        let forced = debugLetter ?? ProcessInfo.processInfo.arguments
            .first { $0.hasPrefix(Self.launchArgument) }
            .flatMap { StartPath(rawValue: String($0.dropFirst(Self.launchArgument.count))) }
        self.takesPart = takesPart ?? false
        #else
        let forced: StartPath? = nil
        self.takesPart = takesPart ?? (Self.testIsOn && StoreProducts.isOfficialBuild)
        #endif
        isForced = forced != nil
        letter = forced ?? defaults.string(forKey: Self.letterKey).flatMap(StartPath.init(rawValue:))
        done = Set((defaults.stringArray(forKey: Self.doneKey) ?? []).compactMap(StartTip.init(rawValue:)))
        binEmptied = defaults.bool(forKey: Self.emptiedKey)
    }

    // MARK: The letter

    /// Called once per launch, before the first screen. A new install starts to read Apple's number at once, so the
    /// answer is there long before the first screen that is different (after "Allow access").
    func begin(isNewInstall: Bool) {
        // Saved for every new install, also when the test is off: the filter of the first open needs it.
        if isNewInstall { defaults.set(true, forKey: Self.newInstallKey) }
        guard takesPart, letter == nil else { return }
        guard defaults.bool(forKey: Self.newInstallKey), reading == nil else { return }
        reading = Task { [weak self] in
            for wait in [0, 1, 2, 4] {
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                guard let self, self.letter == nil else { return }
                if let id = await self.readID() {
                    if self.letter == nil { self.assign(.letter(forAppTransactionID: id), source: "apple") }
                    return
                }
            }
        }
    }

    /// The letter at the moment the flow needs it. When Apple's number is not there yet, a coin decides. The record
    /// says `coin`, so the report can leave these people out.
    func letterNow() -> StartPath {
        if let letter { return letter }
        guard takesPart, defaults.bool(forKey: Self.newInstallKey) else { return .a }
        let tossed: StartPath = coin() ? .b : .a
        assign(tossed, source: "coin")
        return tossed
    }

    private func assign(_ new: StartPath, source: String) {
        letter = new
        defaults.set(new.rawValue, forKey: Self.letterKey)
        usage?.startPathDecided(new, source: source)
    }

    private static func appleNumber() async -> String? {
        guard let result = try? await AppTransaction.shared else { return nil }
        switch result {
        case .verified(let transaction), .unverified(let transaction, _):
            let id = transaction.appTransactionID
            return id.isEmpty ? nil : id
        }
    }

    /// True for an install that began with a version that has the start test.
    var isNewInstall: Bool { isForced || defaults.bool(forKey: Self.newInstallKey) }

    // MARK: Path B

    var isB: Bool { letter == .b }

    /// Path B, before the first Empty Bin: the price that can close comes each time the person opens the app. True from a
    /// start or a return from the background until a price screen came up.
    private(set) var priceIsDue = true
    /// From the moment the app leaves until the store was read after the return. A plan that came in the meantime (an
    /// approved Ask to Buy, an offer code, another device) must not meet the price, not even for a moment.
    private(set) var waitsForStoreRead = false
    /// Counts the times the app left, so a late answer from an earlier return opens nothing.
    private(set) var departures = 0
    func appWentToBackground() {
        priceIsDue = true
        waitsForStoreRead = true
        departures += 1
    }
    /// The store was read after the return (or the read took too long).
    func storeWasRead(after departure: Int) {
        if departure == departures { waitsForStoreRead = false }
    }
    func priceIsDueAgain() { priceIsDue = true }
    func priceCameUp() { priceIsDue = false }

    /// The bin sheet is on screen. Without it nobody can press Continue on "You cleared".
    var binSheetIsUp = false

    /// Path B before the first Empty Bin, and while the "You cleared" screen is up: a person who never had a plan can
    /// close the price screen and use every tool. `Entitlements.gate` reads it.
    var holdsHardPrice: Bool { isB && (!binEmptied || cleared != nil) }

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
    /// so a person who closes the app on that screen meets the price at the next launch.
    @discardableResult
    func binWasEmptied(bytes: Int64, isEstimated: Bool) -> Bool {
        guard isB, !binEmptied else { return false }
        did(.emptyBin)
        cleared = Cleared(bytes: bytes, isEstimated: isEstimated)   // before `binEmptied`: the price must not flash up
        binEmptied = true
        defaults.set(true, forKey: Self.emptiedKey)
        usage?.startClearedShown()
        return true
    }

    /// Continue on "You cleared" (or its sheet went away): the price with no close button may come now.
    func clearedClosed() {
        guard cleared != nil else { return }
        cleared = nil
        usage?.startClearedClosed()
    }
}
