//
//  Usage.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import AVFoundation
import CloudKit
import CoreTelephony
import Network
import Photos
import StoreKit
import UIKit

/// Records anonymous usage counts and uploads them to CloudKit.
///
/// The app writes one `UsageSession` record per session, from foreground to
/// background, at roughly 1 to 5 KB each. `scripts/usage_report.py` sums
/// sessions into days. Counting is a dictionary increment on the main
/// actor. Nothing here touches PhotoKit, SwiftData, or the network on the
/// main thread. The session saves to UserDefaults on a debounce, so a
/// crash loses at most two seconds of data. A finished session stays
/// queued until an upload succeeds.
///
/// A record never holds an asset id, a file name, a photo's date, a place,
/// an album name, or anything typed by the user. It holds only counts,
/// exact numbers, and choices, with no bucketing. `Usage` itself calls no
/// tracking API (App Store guideline 5.1.2). The ad networks' SDKs live
/// only in `AdEvents.swift`, and nothing in this file hands them a value.
/// Every value here is first-party data, joined with nothing outside the
/// app. The one answer from outside is Apple Ads' own attribution record
/// (`AppleAdsAttribution`), which holds no user or device identifier.
///
/// Upload goes to the container named by `containerID`, which matches
/// `Cloudfull.entitlements`. The simulator and XCTest-hosted test runs
/// never upload.
@MainActor
final class Usage {
    static let shared = Usage()

    // MARK: - Event vocabulary

    enum Mode: String { case videos, photos }
    enum ActionKind: String { case keep, unkeep, delete, share, album, shrink }
    enum ActionSource: String { case rail, doubleTap }
    enum KeepFollowup: String { case swipe, stay, back }
    enum ModeSwitchVia: String { case chin, quickAction, notification, endPage }
    enum ReminderAskAt: String { case firstDelete, endPage }
    enum ReminderAnswer: String { case yes, notNow }
    enum EndPageTap: String { case keepScrolling, toPhotos, toVideos }
    enum ShareTarget: String {
        case messages, mail, save, airDrop, copy, album, cancelled
        case instagram, whatsapp, telegram, signal, facebook, messenger, snapchat, tiktok, x, threads, discord, slack, reddit, pinterest
        case notes, files, print, reminders, shortcuts, markup, other
    }

    /// Maps Apple's activity identifier to a family.
    ///
    /// Every system activity has a fixed `com.apple.UIKit.activity.*` id.
    /// A third-party app shows up under its own bundle id. An unmapped id
    /// returns `other` and counts its raw id alongside it, so the
    /// mapping can grow later.
    static func shareTarget(for raw: String?, albumType: String) -> ShareTarget {
        guard let raw else { return .cancelled }
        if raw == albumType { return .album }
        let r = raw.lowercased()
        // Apple's own activities
        if r.hasSuffix("activity.message") || r.contains("mobilesms") { return .messages }
        if r.hasSuffix("activity.mail") || r.contains("mobilemail") { return .mail }
        if r.contains("savetocameraroll") { return .save }
        if r.hasSuffix("activity.airdrop") || r.contains("airdrop") { return .airDrop }
        if r.hasSuffix("activity.copytopasteboard") || r.contains("pasteboard") { return .copy }
        if r.hasSuffix("activity.print") { return .print }
        if r.hasSuffix("activity.markupasPDF".lowercased()) || r.contains("markup") { return .markup }
        if r.contains("mobilenotes") || r.contains("notes.sharingextension") { return .notes }
        if r.contains("documentmanager") || r.contains("savetofiles") || r.contains("com.apple.files") { return .files }
        if r.contains("reminders") { return .reminders }
        if r.contains("shortcuts") { return .shortcuts }
        // Third-party bundle ids, matched by substring
        if r.contains("burbn") || r.contains("instagram") { return .instagram }
        if r.contains("whatsapp") { return .whatsapp }
        if r.contains("telegra") { return .telegram }
        if r.contains("signal") { return .signal }
        if r.contains("facebook.messenger") || r.contains("messenger") { return .messenger }
        if r.contains("facebook") { return .facebook }
        if r.contains("snapchat") { return .snapchat }
        if r.contains("tiktok") || r.contains("musically") || r.contains("zhiliaoapp") { return .tiktok }
        if r.contains("twitter") || r.contains("atebits") { return .x }
        if r.contains("threads") || r.contains("barcelona") { return .threads }
        if r.contains("discord") { return .discord }
        if r.contains("slack") { return .slack }
        if r.contains("reddit") { return .reddit }
        if r.contains("pinterest") { return .pinterest }
        return .other
    }
    enum Gate: String { case welcome, limited, denied }

    /// A link row in Settings, either "Assistance" or "Check out
    /// Marshall's other projects". One event covers every `Link` on the
    /// screen; the raw URL is never sent, only which fixed link it was.
    enum SettingsLink: String {
        case website, contact, privacy, sourceCode, terms
        case feelsMusic, guestBets, carlyAndTheUniverse, tabzTech, barkBarkBark, instagram
    }
    /// A tip jar product, by its price tier. Matches the last dot-separated
    /// part of the product id (`com.cloudfull.app.tip.10` → `ten`).
    enum TipTier: String { case one = "1", ten = "10", hundred = "100" }
    /// How a started tip purchase ended. Mirrors `TipJar.PurchaseOutcome`;
    /// kept as its own type here so this file stays free of a StoreKit
    /// import.
    enum TipOutcome: String { case success, cancelled, pending }
    /// Why the tip jar has no products to show.
    enum TipUnavailableReason: String { case loadFailed, empty }

    /// A purchasable unlock plan. Only which of the two it was; its price
    /// tier (the last part of the product id, `299`) travels separately.
    /// Never the localized price, currency, or full product id.
    enum PurchaseProduct: String { case monthly, lifetime }
    /// How a purchase attempt ended.
    enum PurchaseOutcome: String { case started, success, cancelled, pending, failed, unverified }
    /// How a tap on "Restore Purchases" ended.
    enum RestoreOutcome: String { case tapped, restored, nothingFound, failed }
    /// The bucket `Entitlements.access` resolved to, for the `entitlement`
    /// fact. Never the exact expiration date or renewal flag.
    enum AccessKind: String { case unknown, fork, debug, legacy, trial, monthly, lifetime, none }
    /// A link row tapped on the paywall screen itself, separate from
    /// `SettingsLink`.
    enum PaywallLink: String { case terms, privacy, support, supportPage, restore, close, tryAgain }
    /// How a timed paywall visit ended, for the `paywall.seconds.*` keys.
    /// `lost` (photo access went away under the cover) counts no seconds.
    enum PaywallClose: String { case dismissed, purchased, restored, unlockedElsewhere, lost }
    /// Why the paywall showed a plain message in place of the plan cards (`paywall.deadEnd.*`).
    enum PaywallDeadEnd: String { case productsFailed, paymentsOff, askToBuyPending }

    /// The iPhone Duo's physical pose, as analytics records it. Mirrors
    /// `DuoPose` (`DuoLayout.swift`), but splits the closed pose into
    /// its two orientations and adds Split View's two halves, which
    /// `DuoPose` itself has no idea of — `poseReported` derives those
    /// from `isSplit` below, not from a `DuoPose` case.
    enum Pose: String {
        case phone, closed1V = "1V", closed1H = "1H", tent
        case openWide = "3", book = "4", openTall = "5", laptop = "6"
        case splitL, splitR
    }
    /// One frame's pose-relevant geometry, read from a host's own
    /// `DuoLayout`/`GeometryReader` locals. A plain `Bool` for the bar
    /// side, not a `HorizontalEdge`, keeps SwiftUI out of this file.
    struct PoseInput: Equatable {
        let pose: DuoPose
        let landscape: Bool
        let barLeading: Bool
        let windowWidth: Int
        /// True only for `FeedView`, the one host that mounts a
        /// `HingeReader`. `PhotoFeedView` and `SettingsView` pass
        /// `hinge: nil` to `resolvedDuoLayout` (see their own comments),
        /// so `classify` can never return `.tent` there — a tab switch
        /// away from Videos while tented would otherwise report `.closed`
        /// (landscape), which `poseReported` would mistake for a real
        /// unfold out of tent.
        let seesHinge: Bool
    }
    /// Maps a `DuoPose` to the pose analytics records. `splitL` means
    /// Cloudfull is on the left half — the half with the leading bar,
    /// which is also the mirrored half.
    ///
    /// `.regularPhone` means "no fold signal classified" — on a phone
    /// that has never shown a foldable hardware signal, that really is
    /// a regular iPhone. On a Duo (`DuoLayout.seenFoldable`), the same
    /// report means the hinge/division read came back empty for this
    /// one frame; the Duo is still closed, not suddenly a different
    /// phone, so this reads as the closed pose instead of `.phone`.
    static func pose(_ p: DuoPose, landscape: Bool) -> Pose {
        switch p {
        case .regularPhone: return DuoLayout.seenFoldable ? (landscape ? .closed1H : .closed1V) : .phone
        case .closed: return landscape ? .closed1H : .closed1V
        case .tent: return .tent
        case .openWide: return .openWide
        case .book: return .book
        case .openTall: return .openTall
        case .laptop: return .laptop
        }
    }
    /// True when the window is narrower than the whole screen by more
    /// than 20pt — a Split View half, not the real closed 1V/1H
    /// window, which fills its screen. Reads the first `UIWindowScene`'s
    /// own `screen.bounds.width`. Only `poseReported` calls this, and
    /// only for `.closed`: an iPad running the iPhone app in
    /// compatibility mode never reaches here, since its pose is
    /// `.regularPhone`, not `.closed`.
    private static func isSplit(windowWidth: Int) -> Bool {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return false }
        return CGFloat(windowWidth) < scene.screen.bounds.width - 20
    }

    /// The mode the user is in right now.
    ///
    /// `creditModeSeconds` must credit the mode that is ending. A read of
    /// `AppModeStore` races the switch. Thus this type keeps its own copy
    /// of the mode. A site with no mode of its own, such as share or
    /// album, reads this too.
    private(set) var mode: Mode = .videos
    static var currentMode: Mode { shared.mode }

    // Actions
    func action(_ kind: ActionKind, source: ActionSource, mode: Mode) {
        let now = Date()
        trailChange(at: now) { $0.addFeed(kind.rawValue, at: now) }
        bump("action.\(mode.rawValue).\(kind.rawValue)")
        if kind == .keep { bump("keepSource.\(mode.rawValue).\(source.rawValue)") }
        if kind == .delete { noteFirstAction(); firstEver("delete"); noteDelete(mode: mode) }
        if kind == .keep { noteFirstAction(); firstEver("keep") }
        if kind == .share || kind == .album || kind == .shrink { noteFirstAction() }
    }
    func keepFollowup(_ result: KeepFollowup) { bump("afterPhotoKeep.\(result.rawValue)") }
    func modeSwitch(to mode: Mode, via: ModeSwitchVia) {
        let now = Date()
        trailChange(at: now) { $0.addFeed("mode.\(mode.rawValue)", at: now) }
        bump("modeSwitch.\(via.rawValue)"); bump("modeSwitchTo.\(mode.rawValue)")
        creditModeSeconds()
        self.mode = mode
    }
    /// Seconds spent in the mode that is ending, credited to it.
    private func creditModeSeconds() {
        guard let since = modeSince else { return }
        bump("secondsIn.\(mode.rawValue)", by: Int(Date().timeIntervalSince(since)))
        modeSince = Date()
    }

    // MARK: - Pose tracker

    /// Called from every host's `.onChange(of: PoseInput, initial: true)`.
    /// A `.closed` report that `isSplit` upgrades to Split View becomes
    /// `splitL`/`splitR` first, before anything below ever sees `.closed`.
    ///
    /// The 1 s debounce stops the short frames in the middle of a fold
    /// or an unfold from becoming transitions of their own.
    func poseReported(_ input: PoseInput) {
        var mapped = Self.pose(input.pose, landscape: input.landscape)
        // Once this phone has ever shown a foldable hardware signal, a
        // `.regularPhone` report is really the closed pose with an
        // empty hinge/division read for this one frame (see `pose`'s
        // own doc comment above), so it can be a Split View half too —
        // the same check `.closed` itself gets.
        if (input.pose == .closed || (input.pose == .regularPhone && DuoLayout.seenFoldable)),
           Self.isSplit(windowWidth: input.windowWidth) {
            mapped = input.barLeading ? .splitL : .splitR
        }
        // `PhotoFeedView`/`SettingsView` have no hinge reader, so a
        // physically tented phone reports as `.closed1H` from them —
        // not a real unfold. Ignore that report outright while tent is
        // still committed, so merely switching tabs away from Videos
        // never counts as leaving tent.
        if mapped == .closed1H, !input.seesHinge, committedPose == .tent {
            return
        }
        guard committedPose != nil else {
            // The first report of the process: no transition, no debounce.
            committedPose = mapped
            poseSince = Date()
            // The very first launch of the process reaches `beginSession`
            // before any host has reported a pose at all, so `startPose`
            // could not be set there yet. Set it from this first report
            // instead, guarded so a later process-wide first report (there
            // is only ever one) cannot overwrite an already-set fact.
            if current.facts["startPose"] == nil { current.facts["startPose"] = mapped.rawValue }
            return
        }
        if mapped == committedPose { pendingPose = nil; return }
        guard mapped != pendingPose?.pose else { return }
        let at = Date()
        pendingPose = (mapped, at)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, self.pendingPose?.at == at else { return }   // a newer report already claimed this window
            self.commitPose(mapped, at: at)
        }
    }
    /// Credits the seconds of the old pose up to `at` — the first
    /// report of the new pose, so the debounce itself never counts as
    /// time in either pose — then bumps the transition.
    ///
    /// Pass `notifyObserver: false` from a caller that is tearing the
    /// session down (`endSession`, for its own trailing `pendingPose`):
    /// the page registered in `foldObserver` belongs to the session
    /// that is ending, and a fold measurement must never cross into
    /// the next one.
    ///
    /// `startPoseFinalized` gives `beginSession`'s own provisional
    /// `startPose` write (see its doc comment) one chance to be
    /// corrected: the first commit of a session, if it lands within
    /// about 2 s of the session's own start, is really that correction
    /// landing late, not an in-session transition — the pose carried
    /// over from before the app backgrounded was already stale by the
    /// time this session began. That one commit overwrites `startPose`
    /// instead of bumping `poseChange` or notifying the fold observer.
    private func commitPose(_ newPose: Pose, at: Date, notifyObserver: Bool = true) {
        let old = committedPose
        creditPoseSeconds(until: at)
        committedPose = newPose
        pendingPose = nil
        let isStartPoseCorrection = !startPoseFinalized && at.timeIntervalSince(current.startedAt) <= 2
        startPoseFinalized = true
        if isStartPoseCorrection {
            // A session that has already ended is sealed: its
            // `startPose` fact is already written for good, so a
            // provisional correction landing late must not reopen it.
            guard current.endedAt == nil else { return }
            current.facts["startPose"] = newPose.rawValue
            return
        }
        if let old {
            bump("poseChange.\(old.rawValue).\(newPose.rawValue)", poseTwin: false)
            // Hands the transition to the Videos tab's active page, if
            // one is registered, so it can measure its own playback —
            // see `setFoldObserver`'s own doc comment. `at` is the
            // fold's own first-report time, not this commit's (1 s
            // later, after the debounce) — the observer needs the real
            // moment of the fold to ask "was I playing right then",
            // not "am I playing a second later".
            if notifyObserver { foldObserver?(old, newPose, at) }
        }
    }
    /// Set by the Videos tab's one active video page (`PlayerPageView`),
    /// so a committed fold/unfold — the same transition `poseChange`
    /// counts, never a raw mid-fold frame — can be measured against
    /// that page's own playback state. `Usage` has no idea of
    /// `AVPlayer`; it only hands the transition, and the fold's own
    /// first-report time, to whichever page registered. `nil` whenever
    /// no video page is active, so nothing fires off the Videos tab at
    /// all.
    private var foldObserver: ((_ from: Pose, _ to: Pose, _ at: Date) -> Void)?
    /// The page id that currently owns `foldObserver` — see
    /// `setFoldObserver`'s own doc comment.
    private var foldObserverOwner: String?
    /// `PlayerPageView` calls this from `.onChange(of: isActive)` and
    /// `.onDisappear`. A non-nil `handler` always registers (the newly
    /// active page always wins); `nil` only clears when `pageID` is
    /// still the current owner, so a page going inactive can never
    /// clobber a different page's registration that happened to run
    /// first, whichever order SwiftUI fires the two `onChange`s in.
    func setFoldObserver(pageID: String, handler: ((_ from: Pose, _ to: Pose, _ at: Date) -> Void)?) {
        if let handler {
            foldObserverOwner = pageID
            foldObserver = handler
        } else if foldObserverOwner == pageID {
            foldObserverOwner = nil
            foldObserver = nil
        }
    }
    /// Whether this fold/unfold's playback kept going: playing at the
    /// fold, and still (or again) playing a moment later. Never
    /// twinned — the pose is already in the key itself.
    func foldPlayback(from: Pose, to: Pose, kept: Bool) {
        bump("foldPlayback.\(from.rawValue).\(to.rawValue).\(kept ? "kept" : "stopped")", poseTwin: false)
    }
    /// How long playback took to resume after a fold stopped it,
    /// bucketed so the report reads a distribution, not a raw average.
    /// `bucket` is one of `lt2`, `lt5`, `ge5`, `never`, `left`.
    func foldResumeSeconds(bucket: String) {
        bump("foldResumeSeconds.\(bucket)", poseTwin: false)
    }
    /// Seconds spent in the pose that is ending, credited to it. Same
    /// shape as `creditModeSeconds`; `until` is a passed-in time, not
    /// always `Date()`, so `commitPose` can credit up to the new pose's
    /// own first-report time instead of now.
    private func creditPoseSeconds(until: Date = Date()) {
        guard let since = poseSince, let pose = committedPose else { return }
        let secs = Int(until.timeIntervalSince(since).rounded())
        if secs > 0 { bump("secondsInPose.\(pose.rawValue)", by: secs, poseTwin: false) }
        poseSince = until
    }
    /// Records the sort, the filters, and the types in force at open as
    /// facts. `sort.*` is set only for a mode that has a sort.
    func filtersInForce(mode: Mode, sort: String? = nil, filters: [String], types: [String]) {
        if let sort { set("sort.\(mode.rawValue)", sort) }
        set("filters.\(mode.rawValue)", filters.joined(separator: ","))
        set("types.\(mode.rawValue)", types.joined(separator: ","))
    }
    /// Records which filter flipped, and whether it turned on or off.
    func filterToggled(mode: Mode, name: String, on: Bool) { bump("\(on ? "filterOn" : "filterOff").\(mode.rawValue).\(name)") }
    func sortChanged(mode: Mode, name: String) { bump("sortChanged.\(mode.rawValue).\(name)") }
    func filterChange(mode: Mode) { bump("filterChange.\(mode.rawValue)"); postsSeenSinceFilter = 0 }
    func filterReset(mode: Mode) { bump("filterReset.\(mode.rawValue)"); bump("postsSeenBeforeFilterReset.\(mode.rawValue)", by: postsSeenSinceFilter); postsSeenSinceFilter = 0 }
    func onThisDateEndReached(mode: Mode) { bump("onThisDateEndPage.\(mode.rawValue).reached") }
    func onThisDateEnd(mode: Mode, tap: EndPageTap) { bump("onThisDateEndPage.\(mode.rawValue).\(tap.rawValue)") }
    func reminderAsk(answer: ReminderAnswer, at: ReminderAskAt) { bump("dailyReminderAsk.\(at.rawValue).\(answer.rawValue)") }

    /// Apple Ads attribution, written beside `installChannel`: sets every key in
    /// `facts.usageFacts` and removes the `appleAds.*` keys it lacks.
    func appleAdsFacts(_ facts: AppleAdsFacts) {
        let values = facts.usageFacts
        for key in ["appleAds.attribution", "appleAds.campaignId", "appleAds.adGroupId", "appleAds.keywordId",
                    "appleAds.claimType", "appleAds.conversionType", "appleAds.supplyPlacement"] {
            if let value = values[key] { set(key, value) } else { unset(key) }
        }
    }
    func notificationPermissionAnswered(granted: Bool) { trailAdd(granted ? "notif.allowed" : "notif.denied"); bump(granted ? "notificationPermission.allowed" : "notificationPermission.denied") }
    enum NotificationKind: String { case daily, streak, friendJoined, friendPaid }
    /// One flag plus a kind, so a future notification type becomes a new
    /// value, not a new key.
    func notificationTap(_ kind: NotificationKind) {
        bump("notificationTap.\(kind.rawValue)")
        set("openedFromNotification", "1"); set("notificationKind", kind.rawValue)
        notificationTapAt = Date()
    }
    func pullRefresh(mode: Mode) { bump("pullRefresh.\(mode.rawValue)") }
    func pinch() { bump("photoPinchZoom") }
    func holdFastForward() { bump("video.fastForwardHold") }
    func scrub() { bump("video.scrub") }
    /// Counts each tap, not the resulting state.
    func muteToggled(nowMuted: Bool) { bump(nowMuted ? "muteButton.muted" : "muteButton.unmuted") }
    func liveToggled(nowOn: Bool) { bump(nowOn ? "liveSwitch.turnedOn" : "liveSwitch.turnedOff") }
    /// The app has no hold gesture on a Live Photo. A play is an auto-play
    /// when the photo is near the center of the screen, or a single-tap
    /// replay.
    func livePlayed(byTap: Bool) { bump(byTap ? "livePlay.tap" : "livePlay.auto") }
    func switcherOpened() { bump("modeSwitcherOpened") }
    /// A tap on the tab already shown in the tab switcher: the switcher
    /// was opened and put away with no change. A pick of another tab is
    /// already counted by `modeSwitch.chin`/`modeSwitchTo.<mode>` or
    /// `settingsOpened`, so it is not counted again here.
    func switcherCancelled() { bump("modeSwitcherCancelled") }
    func keepTapNoop(mode: Mode) { bump("keepTapOnAlreadyKept.\(mode.rawValue)") }
    func shrinkSheetOpened() { bump("shrink.sheet") }
    func shrinkCancelled() { bump("shrink.cancel") }
    /// How a started shrink ended: `done`, `failed`, `originalKept.<liked|cancelled|queueRefused>`.
    func shrinkOutcome(_ outcome: String) { bump("shrink.\(outcome)") }
    /// Exact bytes a finished shrink saved, summed by the report script
    /// into the total storage saved.
    func shrinkSaved(bytes: Int64) { bump("bytesFreed.byShrink", by: Int(clamping: bytes)); bump("bytesFreed.total", by: Int(clamping: bytes)) }
    func binOpened() { bump("bin.open") }
    func binPreviewOpened() { bump("bin.preview") }
    func albumPickerCancelled() { bump("album.cancel") }
    func settingsOpened() { bump("settingsOpened") }
    func settingChanged(_ name: String) { bump("setting.\(name)") }
    /// A tap on any of the outbound `Link` rows in Settings, caught in one
    /// place by an `OpenURLAction` on the List. Counted on tap, not on
    /// whether Safari finished opening.
    func settingsLinkTapped(_ link: SettingsLink) { bump("settingsLink.\(link.rawValue)") }
    // `showWelcomeTapped` was sent up to 1.1. Its button is gone: it is documented only.
    func showOnboardingAgainTapped() { bump("showOnboardingAgainTapped") }
    /// A tap on "Turn on notifications in iOS Settings", the button shown
    /// only once the daily reminder's notification permission is denied.
    func settingsOpenIOSSettingsTapped() { bump("settingsOpenIOSSettingsTapped") }
    /// A tap on the Language row in Settings. It opens the app's page in the iOS Settings app.
    func settingsLanguageTapped() { bump("settings.language.tapped") }
    /// A tap on the "Rate Cloudfull on the App Store" row in Settings. It opens the App Store's write-review page.
    func settingsRateTapped() { bump("settings.rate.tapped") }
    /// Which success moment raised an App Store rating request (`review.requested.<trigger>`).
    enum ReviewTrigger: String { case binEmptied, shrinkFinished, historyEnd }
    /// The app asked iOS to show the rating prompt. iOS decides whether it shows. Not a user event.
    func reviewRequested(_ trigger: ReviewTrigger) { bump("review.requested.\(trigger.rawValue)", userEvent: false, poseTwin: false) }
    // Tip jar. `tipTapped` fires on the button tap, before StoreKit's
    // purchase sheet appears; `tipOutcome` fires once StoreKit returns.
    // Never records a price, only the fixed tier.
    func tipTapped(_ tier: TipTier) { bump("tip.tapped.\(tier.rawValue)") }
    func tipOutcome(_ tier: TipTier, _ outcome: TipOutcome) { bump("tip.outcome.\(tier.rawValue).\(outcome.rawValue)") }
    func tipProductsUnavailable(_ reason: TipUnavailableReason) { bump("tip.unavailable.\(reason.rawValue)") }

    // Paywall and purchase. The plan, its price tier (the last part of the
    // product id, such as `299`), and the outcome. Never the localized
    // price, currency, amount paid, full product id, transaction id, or
    // offer code.
    /// A paywall was raised, by what required it. `Entitlements.require`
    /// and `presentPaywall` both call this before showing it.
    /// `alreadyUnlocked` is true for a Settings visit by someone who has
    /// access already: that visit is not timed.
    func paywallShown(_ source: Entitlements.PaywallSource, alreadyUnlocked: Bool = false, hardReason: String? = nil, at: Date = Date()) {
        hardPaywallVisit = false   // set again below when this raise is a hard one
        savingsBandVisit = false   // set again by `savingsBandShown` when this visit shows the band
        // A paywall re-presented while a timed clock runs keeps its start.
        if paywallTimed, paywallClock != nil, !alreadyUnlocked {
            // keep the running clock
        } else {
            paywallTimed = !alreadyUnlocked
            paywallClock = alreadyUnlocked ? nil : at
            paywallVisitLeftApp = false
        }
        paywallSourceNow = source
        paywallAwaitingReturn = false
        paywallLinkMarker = nil
        if !alreadyUnlocked { trailAdd("paywall.\(source.rawValue)", at: at) }
        bump("paywall.shown.\(source.rawValue)")
        paywallShownThisSession += 1
        raise("paywall.shownInSession", to: paywallShownThisSession)
        firstEver("paywall")
        if paywallShownThisSession == 1 {
            set("postsSeenBeforeFirstPaywall", String(postsSeenThisSession))
        }
        if let hardReason { hardPaywallShown(reason: hardReason) }
    }
    // Hard paywall (1.3.3). New keys only.
    /// A hard paywall was raised (also the onboarding-end paywall when it is a hard one).
    /// `reason` is `neverPaid`, `trialExpired`, `lapsed`, `refunded` or `familyEnded` (`AccessGate.hardReason`).
    private func hardPaywallShown(reason: String) {
        hardPaywallVisit = true
        bump("paywall.hard.shown", userEvent: false, poseTwin: false)
        bump("paywall.hard.reason.\(reason)", userEvent: false, poseTwin: false)
        trailAdd("paywall.hard")
    }
    /// The hard paywall was due but this launch had no verified fact, so the person stayed FULL (fail open). Once per process.
    func hardGateFailOpen() {
        bump("access.hardGate.unknownFailOpen", userEvent: false, poseTwin: false)
        trailAdd("hardGate.failOpen")
    }
    /// How a hard paywall visit ended: `trialStarted`, `monthlyBought`, `lifetimeBought`, `restored`, `leftApp`.
    private func hardOutcome(_ word: String) {
        guard hardPaywallVisit else { return }
        bump("paywall.hard.\(word)", userEvent: false, poseTwin: false)
        // The visit's end is counted once. A close comes first, so the visit flag lives until the next raise.
        if word != "leftApp" { hardPaywallVisit = false }
    }
    // `paywall.dismissed*` keys are not written from 1.3.3 on: the paywall has no close button.
    /// The paywall scroll view moved. The caller counts once per visit.
    func paywallScrolled(_ source: Entitlements.PaywallSource) {
        bump("paywall.scrolled.from.\(source.rawValue)", poseTwin: false)
    }
    /// The paywall showed a plain message in place of the plan cards. The caller counts once per
    /// visit and reason. No source, no count.
    func paywallDeadEnd(_ reason: PaywallDeadEnd, source: Entitlements.PaywallSource?) {
        guard let source else { return }
        bump("paywall.deadEnd.\(reason.rawValue).from.\(source.rawValue)", userEvent: false, poseTwin: false)
    }
    /// One plan card reported `.failure` or `.unavailable`. The caller counts once per visit.
    func paywallCardUnavailable(_ plan: PurchaseProduct) {
        bump("paywall.cardUnavailable.\(plan.rawValue)", userEvent: false, poseTwin: false)
    }
    /// The paywall showed while `Entitlements.products` was still empty.
    func paywallCardsNotReady() {
        bump("paywall.cardsNotReady", userEvent: false, poseTwin: false)
    }
    /// A tap on one of the paywall's own outbound links.
    func paywallLink(_ name: PaywallLink) { bump("paywall.link.\(name.rawValue)") }
    /// "Cancel my monthly plan" in the prompt after a lifetime purchase.
    func upgradePromptCancelTapped() { bump("paywall.upgradePrompt.cancelTapped") }
    /// A lifetime purchase made while a paid monthly plan was live (auto-renew on or off).
    func lifetimeFromMonthly() { bump("purchase.lifetime.fromMonthly", userEvent: false) }
    /// A lifetime purchase made while a monthly trial was live.
    func lifetimeFromTrial() { bump("purchase.lifetime.fromTrial", userEvent: false) }

    // Paywall time. One clock per visit, whole seconds, truncated like the
    // gate screens. None of these move the idle clock: a close, leaving
    // the app and coming back are not new taps.
    /// The paywall closed. Adds the visit's seconds under the outcome, if
    /// the visit was timed and a clock was running.
    func paywallClosed(_ outcome: PaywallClose, at: Date = Date()) {
        if outcome != .lost { trailAdd("paywallClose.\(outcome.rawValue)", at: at) }
        defer { paywallTimed = false; paywallClock = nil; paywallAwaitingReturn = false; paywallLinkMarker = nil; paywallSourceNow = nil }
        guard paywallTimed, let start = paywallClock, outcome != .lost else { return }
        let seconds = max(0, Int(at.timeIntervalSince(start)))
        // `timedClose.<outcome>` counts the visits whose seconds were added,
        // so the report divides seconds by the matching count.
        bump("paywall.seconds.\(outcome.rawValue)", by: seconds, userEvent: false)
        bump("paywall.timedClose.\(outcome.rawValue)", userEvent: false)
        // K13 and K15: the same, split by the source that raised the paywall.
        if let source = paywallSourceNow {
            bump("paywall.seconds.\(outcome.rawValue).from.\(source.rawValue)", by: seconds, userEvent: false)
            bump("paywall.timedClose.\(outcome.rawValue).from.\(source.rawValue)", userEvent: false)
            // A close under 3 s of a visit that never left the app ("just closed it").
            if outcome == .dismissed, seconds < 3, !paywallVisitLeftApp {
                bump("paywall.quickDismiss.from.\(source.rawValue)", userEvent: false)
            }
        }
    }
    /// A tap on a paywall link row, noted right before the app leaves, so
    /// the next `paywallLeftApp` is told apart from a plain background.
    func paywallLeavingViaLink(_ name: PaywallLink, at: Date = Date()) {
        paywallLinkMarker = (name, at)
    }
    /// The app went to the background with the paywall up. Call before
    /// the session is sealed, so the counts land in the session that ends.
    func paywallLeftApp(at: Date = Date()) {
        guard paywallTimed, let start = paywallClock else { return }
        let seconds = max(0, Int(at.timeIntervalSince(start)))
        if let marker = paywallLinkMarker, (0...5).contains(at.timeIntervalSince(marker.at)) {
            bump("paywall.leftApp.viaLink.\(marker.name.rawValue)", userEvent: false)
            bump("paywall.seconds.leftApp.viaLink", by: seconds, userEvent: false)
            bump("paywall.timedClose.viaLink", userEvent: false)
        } else {
            bump("paywall.leftApp", userEvent: false)
            bump("paywall.seconds.leftApp", by: seconds, userEvent: false)
            bump("paywall.timedClose.leftApp", userEvent: false)
            if let source = paywallSourceNow { bump("paywall.leftApp.from.\(source.rawValue)", userEvent: false) }
        }
        paywallVisitLeftApp = true
        hardOutcome("leftApp")
        paywallLinkMarker = nil
        paywallClock = nil
        paywallAwaitingReturn = true
    }
    /// Maps a product id's plan prefix to its plan, e.g.
    /// `com.cloudfull.app.unlock.monthly.299` → `.monthly`.
    static func purchaseProduct(for productID: String) -> PurchaseProduct? {
        if productID.hasPrefix(StoreProducts.monthlyPrefix) { return .monthly }
        if productID.hasPrefix(StoreProducts.lifetimePrefix) { return .lifetime }
        return nil
    }
    /// `fromMessageSheet` (1.3.12): the Apple sheet was opened by the trial button of the "Message me" sheet. It adds
    /// `purchase.monthly.trialStart.fromMessageSheet` to a trial start and `purchase.monthly.cancelled.fromMessageSheet`
    /// to a cancel. The old keys are unchanged.
    func purchase(_ product: PurchaseProduct, _ outcome: PurchaseOutcome, from source: Entitlements.PaywallSource? = nil, tier: String? = nil, isTrial: Bool = false, fromMessageSheet: Bool = false) {
        // The plan tap and the Apple sheet open at the same moment: `started`.
        trailAdd(outcome == .started ? "plan.\(product.rawValue)" : (outcome == .success ? (isTrial ? "trial" : "paid") : outcome.rawValue))
        bump("purchase.\(product.rawValue).\(outcome.rawValue)")
        // The same outcome, split by the product's price tier, so a price
        // test can be filtered by plan and tier. The line above stays the
        // unchanged total.
        if let tier { bump("purchase.\(product.rawValue).\(tier).\(outcome.rawValue)") }
        if outcome == .cancelled, product == .monthly, fromMessageSheet {
            bump("purchase.monthly.cancelled.fromMessageSheet", userEvent: false, poseTwin: false)
        }
        if outcome == .success {
            // 1.3.5: `purchase.monthly.success` counts a free-trial start too (since 1.3.3). This key counts the
            // trial starts alone, so a report can tell them from paid months. Buyers are still `firstPaid.*`.
            if product == .monthly, isTrial {
                bump("purchase.monthly.trialStart")
                if let tier { bump("purchase.monthly.\(tier).trialStart") }
                // 1.3.12: the same trial start, on a paywall that showed the saving band (no join needed in the report).
                // Only a sale from the numbers screen's paywall counts (`.onboardingEnd` or `.hardReplay`); a `Transaction.updates` sale has no source, a Settings sale has `.settings`.
                if savingsBandVisit, source == .onboardingEnd || source == .hardReplay { bump("purchase.monthly.trialStart.afterSavings", userEvent: false, poseTwin: false) }
                // 1.3.12: the same trial start, when the person began it from the "Message me" sheet.
                if fromMessageSheet { bump("purchase.monthly.trialStart.fromMessageSheet", userEvent: false, poseTwin: false) }
            }
            if product == .lifetime, savingsBandVisit, source == .onboardingEnd || source == .hardReplay {
                bump("purchase.lifetime.success.afterSavings", userEvent: false, poseTwin: false)
            }
            hardOutcome(product == .lifetime ? "lifetimeBought" : (isTrial ? "trialStarted" : "monthlyBought"))
            firstEver("purchase")
            // Which locked action the buyer had tapped when the paywall
            // rose, so "which action converts?" has an answer.
            if let source { bump("purchase.\(product.rawValue).from.\(source.rawValue)") }
        }
    }
    /// K17: the plan button was tapped (StoreKit's purchase start), split by the paywall source.
    /// The key does not end in `.started`, so it never joins the `purchase.<p>.started` total.
    func purchaseStarted(_ product: PurchaseProduct, from source: Entitlements.PaywallSource?) {
        guard let source else { return }
        bump("purchase.\(product.rawValue).startFrom.\(source.rawValue)", userEvent: false, poseTwin: false)
    }
    /// K18: the sheet ended without a sale. `word` is `cancelFrom`, `pendingFrom` or `unverifiedFrom`.
    func purchaseOutcomeFrom(_ product: PurchaseProduct, _ word: String, _ source: Entitlements.PaywallSource?) {
        guard let source else { return }
        bump("purchase.\(product.rawValue).\(word).\(source.rawValue)", userEvent: false, poseTwin: false)
    }
    /// K23: why a purchase attempt failed. `reason` comes from `Entitlements.purchaseErrorReason`.
    func purchaseError(_ reason: String) { bump("purchaseError.\(reason)", userEvent: false, poseTwin: false) }
    /// K24: a sale that reached the app only through `Transaction.updates`, split by whose it is.
    /// Kept through `countKept`: StoreKit can call while no session is open.
    func purchaseElsewhere(_ product: PurchaseProduct, owner: String) {
        countKept("purchaseElsewhere.\(product.rawValue).\(owner)")
    }
    /// K19: how a restore ended, split by the paywall that was up. Never `cancelled`.
    func restoreFrom(_ outcome: RestoreOutcome, _ source: Entitlements.PaywallSource?) {
        guard let source, outcome != .tapped else { return }
        bump("restore.\(outcome.rawValue).from.\(source.rawValue)", userEvent: false, poseTwin: false)
    }
    /// A purchase was completed by redeeming an App Store offer code.
    /// Never the code itself.
    func purchaseViaOfferCode() { bump("purchase.viaOfferCode") }
    /// A monthly plan's free month from an offer code (referral). It writes the keys that an offer code counts in
    /// `handle`, with the same meaning, and keeps them when no session is open. No money moved, so it writes no
    /// "bought" word, no trial start, no hard paywall outcome and no paywall source.
    func codeMonth(tier: String?, owner: String) {
        countKept("purchase.viaOfferCode")
        countKept("purchase.monthly.success")
        if let tier { countKept("purchase.monthly.\(tier).success") }
        countKept("purchaseElsewhere.monthly.\(owner)")
    }
    func restore(_ outcome: RestoreOutcome) {
        bump("restore.\(outcome.rawValue)")
        if outcome == .restored { hardOutcome("restored") }
    }
    func manageSubscriptionOpened() { bump("manageSubscriptionOpened") }

    // Renewals, refunds and the app's own ad measurement. Counts and fixed-set facts only: never a
    // transaction id, an amount, a currency or free text. None of these is a user action, so none
    // moves the idle clock or gets a pose twin.
    /// A verified monthly unlock transaction with the reason `.renewal` that was not revoked.
    /// `TransactionUsage` calls it once per transaction id.
    func renewal(tier: String?) {
        countKept("renewal.monthly")
        if let tier { countKept("renewal.monthly.\(tier)") }
    }
    /// The same renewal seen on a install that did not make the purchase (the buyer's other device).
    func renewalOtherInstall() { countKept("renewalOtherInstall.monthly") }
    /// The same renewal when the transaction has no `appAccountToken`.
    func renewalNoToken() { countKept("renewalNoToken.monthly") }
    /// A verified unlock transaction that has a revocation date. `TransactionUsage` calls it once per
    /// transaction id.
    func refund(_ product: PurchaseProduct, tier: String?) {
        countKept("refund.\(product.rawValue)")
        if let tier { countKept("refund.\(product.rawValue).\(tier)") }
    }
    /// The same refund seen on an install that did not make the purchase.
    func refundOtherInstall(_ product: PurchaseProduct) { countKept("refundOtherInstall.\(product.rawValue)") }
    /// The same refund when the transaction has no `appAccountToken`.
    func refundNoToken(_ product: PurchaseProduct) { countKept("refundNoToken.\(product.rawValue)") }
    /// One count of the ad measurement code (`ads.sent.*`, `ads.purchase.*`). The key is built by
    /// `AdUsage.sent` and `AdUsage.purchase` from fixed sets.
    func adsCount(_ key: String) { countKept(key) }
    /// One count of the first-payment marker (`firstPaid.*`, K25 to K27). StoreKit can call while no
    /// session is open, so it is kept like the renewal counts.
    func firstPaymentCount(_ key: String) {
        countKept(key)
        // A friend's first real monthly charge (referral). The plan that a code started is this install's.
        if key == "firstPaid.monthly", installFact("referral.joined") == "1" { referralFirstPaid() }
    }

    /// Counts for the keys of renewals, refunds and the ad code only. A count that arrives while no
    /// session is open (the last one ended in the background, the next one has not begun) is kept
    /// and added to the next session, in memory and in `UserDefaults`, so it is not lost with the
    /// process. Every other key keeps using `bump`, which drops such a count.
    private func countKept(_ key: String) {
        if current.endedAt == nil {
            bump(key, userEvent: false, poseTwin: false)
        } else {
            pendingCounts[key, default: 0] += 1
            defaults.set(pendingCounts, forKey: Self.pendingCountsKey)
        }
    }
    /// Adds the kept counts to the open session and forgets them.
    private func mergePendingCounts() {
        guard !pendingCounts.isEmpty, current.endedAt == nil else { return }
        for (key, n) in pendingCounts { current.counts[key, default: 0] += n }
        pendingCounts = [:]
        // The session is written before the kept counts are forgotten, so a kill in the first
        // seconds (before the 2 s save loop) cannot lose them.
        saveNow()
        defaults.removeObject(forKey: Self.pendingCountsKey)
        markDirty()
    }
    /// One fact of the ad measurement code (`ads.state`, `ads.sinks`, `ads.gateRead`, `ads.conversionWriter`,
    /// `ads.conversionValue`, `storefront`). Kept in memory and written again into each new session,
    /// because the ad launch runs once per process and a session can end and begin again.
    func adsFact(_ key: String, _ value: String) {
        adFacts[key] = value
        set(key, value)
    }
    /// An install fact: a fact that holds for the whole install, written into the open session now and
    /// into every later session by `appOpened`. Stored in `usage.installFacts` in `UserDefaults`.
    /// The key and value are fixed words or whole numbers, never free text.
    func setInstallFact(_ key: String, _ value: String) {
        var facts = installFacts
        facts[key] = value
        defaults.set(facts, forKey: Self.installFactsKey)
        set(key, value)
    }
    func installFact(_ key: String) -> String? { installFacts[key] }

    // MARK: The start test (paths A and B, `StartPathStore`). New keys, no older key changes its meaning.

    /// `start.path` (`A` or `B`) and `start.pathSource` (`apple` or `coin`) go into this session and every later one.
    func startPathDecided(_ letter: StartPath, source: String) {
        setInstallFact("start.path", letter.rawValue)
        setInstallFact("start.pathSource", source)
    }
    /// Path B: the person used a tool, so its tip went away. Once per tip and install.
    func startTipDone(_ tip: StartTip) {
        bump("start.tip.\(tip.rawValue)", userEvent: false, poseTwin: false)
        trailAdd("tip.\(tip.rawValue)")
    }
    /// Path B: the "You cleared" screen after the first Empty Bin, once per install.
    func startClearedShown() { bump("start.cleared.shown", userEvent: false, poseTwin: false); trailAdd("cleared") }
    func startClearedClosed() { bump("start.cleared.closed", userEvent: false, poseTwin: false) }
    /// Both paths, new installs: the first feed opened with the Shrinkable filter on, or without it.
    func startFirstFilter(shrinkable: Bool) { setInstallFact("start.firstFilter", shrinkable ? "shrinkable" : "none") }
    /// The app took its own Shrinkable filter off again because no video matched.
    func startFirstFilterDropped() { bump("start.firstFilter.dropped", userEvent: false, poseTwin: false) }

    // MARK: The streak, the next plan, the bin tip (1.3.15). New keys only. "Seen" keys are not user events.

    /// The three install facts of the streak. Written into this session and every later one.
    func streakFacts(current: Int, best: Int, brokenCount: Int) {
        setInstallFact("streak.current", String(current))
        setInstallFact("streak.best", String(best))
        setInstallFact("streak.brokenCount", String(brokenCount))
    }
    /// A streak broke: the length it had and the days the person was away (session facts), and one count.
    func streakBroke(length: Int, daysAway: Int) {
        set("streak.brokenLength", String(length))
        set("streak.daysAway", String(daysAway))
        bump("streak.broken", userEvent: false, poseTwin: false)
    }
    func streakPillShown() { bump("streak.pill.shown", userEvent: false, poseTwin: false) }
    func streakBigDayShown(_ day: Int) { bump("streak.bigDay.shown.\(day)", userEvent: false, poseTwin: false) }
    func streakBigDayShare() { bump("streak.bigDay.share", poseTwin: false) }
    func streakWelcomeBackShown() { bump("streak.welcomeBack.shown", userEvent: false, poseTwin: false) }

    func binTipShown() { bump("binTip.shown", userEvent: false, poseTwin: false) }
    func binTipTapped() { bump("binTip.tapped", poseTwin: false) }
    func binCardShown() { bump("binCard.shown", userEvent: false, poseTwin: false) }

    /// The screen after Empty Bin: `kind` is `plan`, `near`, `total` or `reached`.
    func clearedShown(kind: String) { bump("cleared.shown.\(kind)", userEvent: false, poseTwin: false) }
    func clearedClosed() { bump("cleared.closed", poseTwin: false) }
    func clearedShare() { bump("cleared.share", poseTwin: false) }
    /// The GB to the next plan as a band only: `0-10`, `10-25`, `25-50`, `50+`.
    func clearedGBToGo(band: String) { set("cleared.gbToGo", band) }
    /// A plan reached for the first time: `50GB`, `200GB`, `2TB` or `6TB`.
    func nextPlanReached(_ tier: String) { bump("nextPlan.reached.\(tier)", userEvent: false, poseTwin: false) }
    func nextPlanShowMeHow() { bump("nextPlan.showMeHow", poseTwin: false) }
    func nextPlanPlanLink() { bump("nextPlan.planLink", poseTwin: false) }
    /// Which link opened: `direct`, `subscriptions` or `steps`.
    func nextPlanLink(_ kind: String) { bump("nextPlan.link.\(kind)", poseTwin: false) }

    func streakReminderSwitched(on: Bool) { bump(on ? "streakReminder.on" : "streakReminder.off") }
    func streakReminderSetting(on: Bool) { set("streakReminderOn", on ? "1" : "0") }

    // MARK: Referral, "Give a month, get a month". New keys only. Never a code, an Apple number or a hash of
    // one, and nothing here is joined with the referral server.

    /// From which screen: the gift screen, or every other share screen (`settings`).
    enum ReferralPlace: String { case gift, settings }
    /// Where the code box was opened.
    enum ReferralCodePlace: String { case paywall, settings }
    /// How a good code came in.
    enum ReferralCodeSource: String { case link, paste, typed }
    /// How a check from the code box ended.
    enum ReferralPasteResult: String { case good, noCode, badCode, ownCode, offline, hadPlan }
    enum ReferralPushAnswer: String { case asked, yes, no, off }

    func referralGiftShown() { bump("referral.gift.shown", userEvent: false, poseTwin: false) }
    func referralSettingsOpened() { bump("referral.settings.opened", poseTwin: false) }
    func referralShareTap(_ place: ReferralPlace) { bump("referral.share.tap.\(place.rawValue)", poseTwin: false) }
    /// Where the link went, in the words of `shareTarget.<target>`.
    func referralShare(_ target: ShareTarget) { bump("referral.share.\(target.rawValue)", poseTwin: false) }
    func referralSkip(_ place: ReferralPlace) { bump("referral.skip.\(place.rawValue)", poseTwin: false) }
    func referralPasteTap() { bump("referral.paste.tap", poseTwin: false) }
    func referralPasteResult(_ result: ReferralPasteResult) {
        bump("referral.paste.result.\(result.rawValue)", userEvent: false, poseTwin: false)
    }
    func referralRewardShown() { bump("referral.reward.shown", userEvent: false, poseTwin: false) }
    func referralRewardTaken() { bump("referral.reward.taken", poseTwin: false) }
    func referralRewardClosed() { bump("referral.reward.closed", poseTwin: false) }
    func referralRewardCancelled() { bump("referral.reward.cancelled", poseTwin: false) }
    /// The free months of one confirm. Only Apple's offer lengths are written.
    func referralRewardMonths(_ months: Int) {
        guard [1, 2, 3, 6, 12].contains(months) else { return }
        bump("referral.reward.months.\(months)", userEvent: false, poseTwin: false)
    }
    func referralRewardWaits() { bump("referral.reward.waits", userEvent: false, poseTwin: false) }
    func referralCodeOpen(_ place: ReferralCodePlace) { bump("referral.code.open.\(place.rawValue)", poseTwin: false) }
    func referralCodeSource(_ source: ReferralCodeSource) {
        bump("referral.code.source.\(source.rawValue)", userEvent: false, poseTwin: false)
    }
    func referralPush(_ answer: ReferralPushAnswer) {
        bump("referral.push.\(answer.rawValue)", userEvent: answer != .asked, poseTwin: false)
    }
    func referralHasAppShown() { bump("referral.hasApp.shown", userEvent: false, poseTwin: false) }
    /// Install fact: this person started, or set, the free month from a friend. `Entitlements` writes the
    /// same fact when the month starts.
    func referralJoined() { setInstallFact("referral.joined", "1") }
    /// Install fact: this friend paid the first real charge.
    func referralFirstPaid() { setInstallFact("referral.firstPaid", "1") }
    /// Install facts of a person with a code, after each server answer.
    func referralSharerFacts(joined: Int, paid: Int, monthsEarned: Int, monthsUsed: Int) {
        setInstallFact("referral.friendsJoined", String(joined))
        setInstallFact("referral.friendsPaid", String(paid))
        setInstallFact("referral.monthsEarned", String(monthsEarned))
        setInstallFact("referral.monthsUsed", String(monthsUsed))
    }

    // MARK: Onboarding trail (`onboarding.trail`, see `OnboardingTrail`)

    private static let trailKey = "usage.onboardingTrail"
    private var trailState: OnboardingTrail?
    private var trailLoaded = false
    /// The stored trail, or nil for an install that never started one (an
    /// install that finished its onboarding before this build).
    private var trail: OnboardingTrail? {
        if !trailLoaded {
            trailLoaded = true
            trailState = defaults.data(forKey: Self.trailKey).flatMap { try? JSONDecoder().decode(OnboardingTrail.self, from: $0) }
        }
        return trailState
    }

    /// The trail line so far (nil: this install has no trail).
    var onboardingTrailLine: String? { trail.flatMap { $0.tokens.isEmpty ? nil : $0.line } }
    private var trailDirty = false

    /// Changes the trail. The new line goes into the open session's facts as
    /// `onboarding.trail` now (in memory), and every later session gets it
    /// from `appOpened`. The trail itself is written to UserDefaults by the
    /// session's save loop (at most 2 s later), when the app goes to the
    /// background and when a session ends, never once per event. A kill
    /// therefore loses at most the tokens of the last 2 seconds. A trail
    /// starts only when `starts` is true, never from a feed event, and a
    /// Settings replay adds nothing (`ignoresReplay`).
    private func trailChange(starts: Bool = false, at date: Date = Date(), ignoresReplay: Bool = true,
                             _ body: (inout OnboardingTrail) -> Void) {
        if ignoresReplay, onboardingContext?.isReplayRun == true { return }
        var next: OnboardingTrail
        if let existing = trail { next = existing } else if starts { next = OnboardingTrail(startedAt: date) } else { return }
        guard next.isOpen else { return }
        let before = next
        body(&next)
        guard next != before || trailState == nil else { return }
        trailState = next
        trailDirty = true
        set("onboarding.trail", next.line)
    }
    /// Writes the trail to UserDefaults if it changed since the last write.
    private func persistTrail() {
        guard trailDirty, let trailState else { return }
        trailDirty = false
        if let data = try? JSONEncoder().encode(trailState) { defaults.set(data, forKey: Self.trailKey) }
    }
    /// A token for an event that happens in the onboarding or the feed after it.
    private func trailAdd(_ word: String, at date: Date = Date()) {
        trailChange(at: date) { $0.add(word, at: date) }
    }
    private var installFacts: [String: String] {
        defaults.dictionary(forKey: Self.installFactsKey) as? [String: String] ?? [:]
    }
    /// When this install first ran, or `nil` when unknown. `ReviewPrompt` reads the install age from it.
    var installDate: Date? { defaults.object(forKey: Self.installedAtKey) as? Date }
    /// Whole days from install to now, the same count `daysToFirst.*` uses.
    func daysSinceInstallNow() -> Int { Self.daysSinceInstall(defaults: defaults) }
    /// Whole days from install to `date` (for example a transaction's purchase date), never below 0.
    func daysSinceInstall(to date: Date) -> Int {
        Self.wholeDays(from: defaults.object(forKey: Self.installedAtKey) as? Date ?? Date(), to: date)
    }
    /// Pure: whole days from `install` to `date`, never below 0.
    static func wholeDays(from install: Date, to date: Date) -> Int {
        max(0, Calendar.current.dateComponents([.day], from: install, to: date).day ?? 0)
    }
    /// `Entitlements.access`'s bucket, recorded whenever it changes, plus
    /// at every session's own `appOpened`.
    func accessState(_ kind: AccessKind, trialDaysLeft: Int?, subscriptionAgeDays: Int? = nil, autoRenew: Bool? = nil, tier: String? = nil, inGracePeriod: Bool? = nil) {
        // `entitlement` is the latest value; `entitlementAtOpen` is the
        // first one this session, so a session that starts locked and
        // buys still counts as a locked session in the funnel.
        // A brand-new install records `unknown` until its first refresh
        // resolves; that first real value replaces it. A first-session
        // buyer therefore lands in `none` (locked at open), as the line
        // above says, not in `unknown`. A session whose first refresh
        // never resolves (offline) keeps `unknown` until one does.
        let atOpen = current.facts["entitlementAtOpen"]
        if atOpen == nil || (atOpen == AccessKind.unknown.rawValue && kind != .unknown) { set("entitlementAtOpen", kind.rawValue) }
        set("entitlement", kind.rawValue)
        if let trialDaysLeft { set("trial.daysLeft", String(trialDaysLeft)) }
        // How old the monthly plan is on this session, and whether it will
        // renew. A canceller's last sessions carry `autoRenew = false`
        // with the age they reached.
        // `nil` clears the fact, so a session that moved from monthly to
        // lifetime, or lost the plan, does not keep stale subscription facts.
        if let subscriptionAgeDays { set("subscription.ageDays", String(subscriptionAgeDays)) } else { unset("subscription.ageDays") }
        if let autoRenew { set("subscription.autoRenew", autoRenew ? "true" : "false") } else { unset("subscription.autoRenew") }
        // Apple's grace period: the payment failed and the plan still works. `nil` clears it, like the
        // two facts above.
        if let inGracePeriod { set("subscription.inGracePeriod", inGracePeriod ? "true" : "false") } else { unset("subscription.inGracePeriod") }
        if trialDaysLeft == nil { unset("trial.daysLeft") }
        // The price tier of the product that gives access now (`299`).
        // `nil` clears it, so a lapse, or a move to lifetime, never keeps a
        // stale tier.
        if let tier { set("entitlementTier", tier) } else { unset("entitlementTier") }
    }

    /// `pose` is passed in, not read from `poseNow`: the same turn that
    /// enters fullscreen also changes the pose, and the tracker's own
    /// debounce — plus the order `onChange` calls run in across views —
    /// would otherwise tag this event with the OLD pose.
    func fullscreenEntered(pose: Pose) {
        bump("video.rotatedToFullscreen", poseTwin: false)   // the unchanged total
        // A regular iPhone is always `phone`, so its split would only
        // repeat the total. The split is written for Duo shapes only.
        if pose != .phone { bump("video.rotatedToFullscreenIn.\(pose.rawValue)", poseTwin: false) }
    }
    func quickAction(mode: Mode) { bump("quickAction.\(mode.rawValue)") }
    /// The "On this date" home-screen quick action (opens the default mode with that filter on).
    func quickActionOnThisDate() { bump("quickAction.onThisDate") }
    /// The book pose's (4/4W) right-page grid. A tile tap does not close
    /// the after-delete window (open point for the owner).
    func duoGridTap(week: Bool) { bump("duoGrid.tap.\(week ? "week" : "day")", poseTwin: false) }
    func duoGridScrolled() { bump("duoGrid.scroll", poseTwin: false) }

    // Feed
    func postSeen(mode: Mode) {
        bump("postsSeen.\(mode.rawValue)")
        postsSeenSinceFilter += 1
        postsSeenThisSession += 1
    }
    func swipe(mode: Mode, up: Bool) {
        let now = Date()
        trailChange(at: now) { $0.addSwipe(at: now) }
        bump("swipes.\(mode.rawValue)"); if up { bump("swipesBack.\(mode.rawValue)") }
        // Counts the first swipe within 5 seconds of a delete, back or
        // forward.
        closeAfterDeleteWindow(back: up, byButton: false)
    }
    /// Closes the 5-second after-delete window, if one is open — the
    /// half of `swipe`'s own outcome-counting that pose 6's Previous/
    /// Next buttons (`laptopPager`) also need to reach. `back` matches
    /// `swipe`'s own `up`: true for a move that goes back toward the
    /// deleted item's old neighbor, false for one that moves forward.
    private func closeAfterDeleteWindow(back: Bool, byButton: Bool) {
        guard let last = lastDelete, Date().timeIntervalSince(last.at) < 5 else { return }
        let outcome = back ? "back" : "swipe"
        bump("afterDelete.\(last.mode.rawValue).\(outcome)")   // counted under the mode the delete happened in
        if byButton { bump("afterDeleteByButton.\(last.mode.rawValue).\(outcome)", poseTwin: false) }
        lastDelete = nil
    }
    /// Pose 6's Previous/Next pills. The pose 6 swipe counts come from
    /// the twins instead: `swipes.videos@6` and `swipesBack.videos@6`.
    func laptopPager(next: Bool) {
        bump("laptopPager.\(next ? "next" : "previous")", poseTwin: false)
        closeAfterDeleteWindow(back: !next, byButton: true)
    }
    /// Starts the 5-second window after a delete. `swipe` counts a swipe
    /// inside the window. If no swipe occurs, the window counts as `stay`.
    private func noteDelete(mode: Mode) {
        let at = Date()
        // A delete inside the previous delete's window counts as that
        // delete's `stay` outcome: the user stayed and acted.
        if let previous = lastDelete, at.timeIntervalSince(previous.at) < 5 {
            bump("afterDelete.\(previous.mode.rawValue).stay", userEvent: false)
        }
        lastDelete = (at, mode)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard let self, self.lastDelete?.at == at else { return }   // a swipe, or a newer delete, already claimed this window
            self.lastDelete = nil
            self.bump("afterDelete.\(mode.rawValue).stay", userEvent: false)   // the app noticed this, not the user
        }
    }
    /// Records the exact size of a deleted item as the key, so the report
    /// script can compute average resolution and length. A zero width or
    /// height counts as `deleted.<mode>.sizeUnknown`.
    func deleted(mode: Mode, width: Int, height: Int, durationMs: Int = 0) {
        guard width > 0, height > 0 else { bump("deleted.\(mode.rawValue).sizeUnknown"); return }   // deleted before its facts loaded
        bump("deleted.\(mode.rawValue).res.\(width)x\(height)")
        if mode == .videos { bump("deleted.videos.durationMsSum", by: durationMs); bump("deleted.videos.durationCount") }
    }
    /// Counts items of one kind leaving the bin: the total, and the ones
    /// whose size was known, with their bytes. `bytesSum ÷ sizedItemCount`
    /// gives the average size of a deleted video or photo.
    func binEmptied(mode: Mode, items: Int, sizedItems: Int, bytes: Int64) {
        bump("bin.emptied.\(mode.rawValue).itemCount", by: items)
        bump("bin.emptied.\(mode.rawValue).sizedItemCount", by: sizedItems)
        bump("bin.emptied.\(mode.rawValue).bytesSum", by: Int(clamping: bytes))
    }
    /// Records the size the feed actually played, read from the player
    /// item, not the asset's own resolution. Apple does not publish the
    /// on-device proxy size, so this measures it. Compare against
    /// `deleted.videos.res.*`, which carries the asset's true size.
    func videoServed(width: Int, height: Int) {
        guard width > 0, height > 0 else { return }
        bump("video.served.\(width)x\(height)", userEvent: false)
    }
    /// Reads AVFoundation's own log for a clip that finished on screen.
    ///
    /// `droppedFrames` with no `stalls` shows that another task uses the
    /// video decoder. The shrink exporter is the probable cause. A buffer
    /// counter cannot detect this. `video.secondsLogged` is the
    /// denominator: N drops across two seconds is a very different thing
    /// from N drops across ten minutes.
    func videoPlaybackLog(stalls: Int, droppedFrames: Int, secondsWatched: Double) {
        // Logged every time, even with no trouble. Without this, a zero
        // cannot be told apart from a clip with no log at all, and the two
        // mean different things.
        bump("video.clipsLogged", userEvent: false)
        if secondsWatched.isFinite, secondsWatched > 0 {
            bump("video.secondsLogged", by: Int(secondsWatched.rounded()), userEvent: false)
        }
        guard stalls > 0 || droppedFrames > 0 else { return }
        if stalls > 0 { bump("video.logStalls", by: stalls, userEvent: false) }
        if droppedFrames > 0 { bump("video.droppedFrames", by: droppedFrames, userEvent: false) }
        bump("video.clipsWithTrouble", userEvent: false)
    }
    /// A clip that played but returned no access log at all. `accessLog()`
    /// is Apple's network log, and it can be nil for a local file. A zero
    /// in `clipsWithTrouble` means the playback was clean only when this
    /// count is also low.
    func videoNoPlaybackLog() { bump("video.clipsNoLog", userEvent: false) }
    /// The clip ran out of buffered data while it played.
    func videoStalledMidPlay() { bump("video.stalledMidPlay") }
    /// A feed video reached its end and started over while still on screen.
    func videoLooped() { bump("video.loops", userEvent: false) }
    /// Records the bin as it stands when the app leaves the foreground, so
    /// the report can find users who never clear it.
    func binState(items: Int, bytes: Int64) { set("binItemsAtEnd", String(items)); set("binBytesAtEnd", String(bytes)) }

    // Bin
    /// Counts a tap on "Empty Bin". iOS then shows its own confirm sheet.
    /// Compare this count with `binEmptied` to find how many users cancel.
    func binEmptyAttempted() { bump("bin.emptyTapped") }
    func binEmpty(bytes: Int64, oldestDays: Int) {
        bump("bin.emptiedCount")
        // Exact byte counts. `bytesFreed.total` sums deleted and shrink
        // bytes, so the total storage saved does not depend on reading
        // both fields together.
        bump("bytesFreed.byDelete", by: Int(clamping: bytes)); bump("bytesFreed.total", by: Int(clamping: bytes))
        raise("bin.emptiedOldestDaysMax", to: oldestDays)   // the largest age, in days, of an item in the bin when the user empties it
        firstEver("binEmpty")
    }
    /// A tap on Restore in the bin. A Keep that pulls an item back out
    /// does not count here; see `keepPulledFromBin`. `bin.restore` stays
    /// the total, for continuity with older data. `shrunkOriginal` also
    /// splits it into `bin.restore.shrunk` and `bin.restore.deleted`, to
    /// measure whether people still restore shrunk originals after the
    /// bin's "Shrunk" section (plan.md #26).
    func binRestore(shrunkOriginal: Bool) {
        bump("bin.restore")
        bump(shrunkOriginal ? "bin.restore.shrunk" : "bin.restore.deleted")
    }
    /// Counts a Keep on an item that is in the bin queue. The Keep removes
    /// the item from the queue.
    func keepPulledFromBin(mode: Mode) { bump("keepPulledFromBin.\(mode.rawValue)") }
    /// Counts a second trash tap that removes the item from the bin queue
    /// in the feed.
    func unqueuedInFeed(mode: Mode) { bump("unqueuedInFeed.\(mode.rawValue)") }

    // Share / album
    /// Counts the share sheet opening. `action.<mode>.share` counts only
    /// a sheet that finishes on a real target. A cancelled sheet is not
    /// a share.
    func shareSheetOpened() { bump("shareSheetOpened.\(mode.rawValue)"); noteFirstAction() }
    func shareFinished(_ target: ShareTarget, raw: String? = nil) {
        bump("shareTarget.\(target.rawValue)")
        if target != .cancelled, target != .album { bump("action.\(mode.rawValue).share") }
        // Counts the raw activity identifier or third-party bundle id
        // every time. The report uses these counts to check and extend
        // the family map.
        if let raw { bump("shareTargetRaw.\(raw.prefix(64))") }
    }
    func shareFailed() { bump("shareFailed") }
    /// The kind shared: `movie` (video feed), `still` / `live` / `liveMovie` (photo feed).
    func shareKind(_ kind: String) { bump("shareKind.\(kind)") }
    func albumAdded(new: Bool) { bump(new ? "album.new" : "album.existing") }
    func albumSortChanged() { bump("album.sortChanged") }
    // Which app icon the user picked, and a failure to set it.
    func appIconChanged(to name: String) { bump("appIcon.\(name)") }
    func appIconChangeFailed() { bump("appIcon.failed") }
    // The "Cloudfull keeps" album that a Keep writes to.
    func keepAlbumAdded(alreadyThere: Bool) { bump(alreadyThere ? "keepAlbum.alreadyThere" : "keepAlbum.added", userEvent: false) }
    func keepAlbumRemoved() { bump("keepAlbum.removed", userEvent: false) }
    func keepAlbumFailed() { bump("keepAlbum.failed", userEvent: false) }

    // First run and gates
    /// The Limited-access bar above the feed (1.3.8). New keys only: `limitedBar.shown`
    /// (once for each foreground session), `limitedBar.tapped`, and the fact `limitedBarItems`.
    func limitedBarShown(items: Int) {
        set("limitedBarItems", String(items))
        guard current.counts["limitedBar.shown"] == nil else { return }
        bump("limitedBar.shown", userEvent: false)
    }
    func limitedBarTapped() { bump("limitedBar.tapped") }
    /// The Open Settings button on a Limited end or empty state (1.3.8 follow-up). Apart from the bar.
    func limitedNoticeTapped() { bump("limitedNotice.tapped") }

    func gateShown(_ gate: Gate, at: Date = Date()) { bump("gateScreen.\(gate.rawValue).shown"); gateShownAt = at }
    func gateLeft(_ gate: Gate, via: String, at: Date = Date()) {
        bump("gateScreen.\(gate.rawValue).\(via)")
        if let shownAt = gateShownAt { bump("gateScreen.\(gate.rawValue).seconds", by: max(0, Int(at.timeIntervalSince(shownAt)))) }
        gateShownAt = nil
    }

    // First-run onboarding, screen by screen (seven screens, see
    // `OnboardingScreen`). The seconds on a screen count only when the
    // screen is shown and left in the same session, like the gates. A
    // replay from Settings sends none of these (the flow does not call them).
    func onboardingScreenShown(_ screen: OnboardingScreen, at: Date = Date()) {
        bump("onboarding.screen.\(screen.rawValue).shown")
        onboardingScreenClock = (screen, at)
    }
    func onboardingScreenLeft(_ screen: OnboardingScreen, via button: OnboardingButton, at: Date = Date()) {
        bump("onboarding.screen.\(screen.rawValue).\(button.rawValue)")
        // K9: seconds after a return to this screen (a second clock, so
        // `.seconds`/`.timed` keep their meaning).
        if let clock = onboardingReturnClock, clock.screen == screen {
            bump("onboarding.screen.\(screen.rawValue).secondsAfterReturn", by: max(0, Int(at.timeIntervalSince(clock.at))))
            bump("onboarding.screen.\(screen.rawValue).timedAfterReturn", userEvent: false)
            onboardingReturnClock = nil
        }
        // K10: a tap under 2 s after the slide to this screen ended.
        if let context = onboardingContext, context.screen == screen, let still = context.slideEndedAt {
            let since = at.timeIntervalSince(still)
            if since >= 0, since < 2 { bump("onboarding.screen.\(screen.rawValue).\(button.rawValue).quick", userEvent: false) }
        }
        // K3: seconds from the walk-through's Continue showing to its tap,
        // same session only.
        if screen == .walkthrough, button == .continue, let endAt = walkthroughEndAt {
            bump("onboarding.walkthrough.secondsToContinue", by: max(0, Int(at.timeIntervalSince(endAt))))
            bump("onboarding.walkthrough.timedContinue", userEvent: false)
            walkthroughEndAt = nil
        }
        if let clock = onboardingScreenClock, clock.screen == screen {
            bump("onboarding.screen.\(screen.rawValue).seconds", by: max(0, Int(at.timeIntervalSince(clock.at))))
            // The number of visits that have seconds: the divisor of the average.
            bump("onboarding.screen.\(screen.rawValue).timed", userEvent: false)
        }
        onboardingScreenClock = nil
    }
    /// K6, K8, K4: the app went to the background while a first-run
    /// onboarding screen was up (not a replay, not under the paywall).
    /// Called by `flush()` before the session is sealed.
    func onboardingLeftApp(at: Date = Date()) {
        guard let context = onboardingContext, let screen = context.screen,
              !context.isReplay, context.busy != .paywall else { return }
        let name = screen.rawValue
        bump("onboarding.screen.\(name).leftApp", userEvent: false)
        var since: Date?
        if let clock = onboardingScreenClock, clock.screen == screen { since = clock.at }
        else if let clock = onboardingReturnClock, clock.screen == screen { since = clock.at }
        if let since {
            bump("onboarding.screen.\(name).leftAppSeconds", by: max(0, Int(at.timeIntervalSince(since))), userEvent: false)
        }
        if screen == .walkthrough, let step = context.walkthroughStep {
            bump("onboarding.walkthrough.leftAppAt.\(step.rawValue)", userEvent: false)
        }
        onboardingAwaitingReturn = screen
    }
    /// K1: a walk-through step's window started. `end` (Continue shows) also
    /// starts the K3 clock.
    func onboardingWalkthroughStep(_ step: WalkthroughStep, at: Date = Date()) {
        bump("onboarding.walkthrough.step.\(step.rawValue)", userEvent: false)
        if step == .end { walkthroughEndAt = at }
    }
    /// A first-run screen skipped without being shown: `notifications` when
    /// iOS already had a notification answer, `subscribe` when unlocked.
    func onboardingAutoSkipped(_ screen: OnboardingScreen) {
        bump("onboarding.autoSkip.\(screen.rawValue)", userEvent: false)
        // F4: a settled unlock skipped the paywall step.
        if screen == .subscribe { setInstallFact("onboardingPaywallResult", "autoSkipped") }
    }
    /// A first-run screen that WAS shown ended with no tap, because a settled
    /// unlock arrived while it showed (`subscribe`). Not a user event.
    func onboardingClosedByUnlock(_ screen: OnboardingScreen) {
        bump("onboarding.screen.\(screen.rawValue).unlocked", userEvent: false)
        // F4: the paywall step ended with no paywall, as an auto-skip does. The numbers screen is part of that step.
        if screen == .subscribe || screen == .savings { setInstallFact("onboardingPaywallResult", "autoSkipped") }
    }

    // MARK: Numbers screen (1.3.12)
    // New keys only. Money amounts are never recorded: the tier and the price-table key give them. The shown GB are
    // rounded (5 or 10 GB steps), as the person sees them.

    /// The paywall was due from "Keep the best" (hard gate): the numbers screen showed (`shown`) or was skipped.
    /// `savings.outcome` is an install fact: `shown` replaces a skip, a skip never replaces `shown`.
    func savingsDue(_ outcome: SavingsDueOutcome, replay: Bool) {
        bump("savings.paywallDue", userEvent: false, poseTwin: false)
        switch outcome {
        case .shown(let offer):
            if replay { bump("savings.shown.replay", userEvent: false, poseTwin: false) }
            setInstallFact("savings.outcome", "shown")
            setInstallFact("savings.tier", offer.fits.analyticsName)
            setInstallFact("savings.prices", offer.pricesKey)
            setInstallFact("savings.libraryGB", String(offer.libraryGB))
            setInstallFact("savings.deleteGB", String(offer.deleteGB))
        case .skipped(let reason):
            bump("savings.skip.\(reason.rawValue)", userEvent: false, poseTwin: false)
            if installFact("savings.outcome") != "shown" { setInstallFact("savings.outcome", "skip.\(reason.rawValue)") }
        }
    }
    /// "Start saving" was tapped; `years` is the segment (1, 5 or 10). `replay` adds the hard-replay key.
    func savingsStartSaving(years: Int, replay: Bool) {
        if replay { bump("savings.startSaving.replay", userEvent: false, poseTwin: false) }
        bump("savings.startSaving.years.\(years)", userEvent: false, poseTwin: false)
    }
    /// A tap that changed the segment (the caller sends only a real change).
    func savingsYears(_ years: Int) { bump("savings.years.\(years)", userEvent: false, poseTwin: false) }
    /// How long the estimator took, in milliseconds.
    func savingsEstimateMs(_ ms: Int) { set("savings.estimateMs", String(max(0, ms))) }
    /// The estimate was still running when the paywall was due, or at its safety limit.
    func savingsEstimateTimedOut() { bump("savings.estimate.timedOut", userEvent: false, poseTwin: false) }
    /// Too few file sizes could be read for an estimate.
    func savingsEstimateFewSamples() { bump("savings.estimate.fewSamples", userEvent: false, poseTwin: false) }
    /// The paywall showed with the band. The paywall view calls it once per visit, when the band is on screen.
    func savingsBandShown(source: Entitlements.PaywallSource) {
        savingsBandVisit = true
        bump("paywall.savingsBand.shown", userEvent: false, poseTwin: false)
        bump("paywall.savingsBand.shown.from.\(source.rawValue)", userEvent: false, poseTwin: false)
        trailAdd("paywall.band")
    }
    /// The band was dropped on a short screen (375 x 667).
    func savingsBandDroppedCompact() { bump("paywall.savingsBand.droppedCompact", userEvent: false, poseTwin: false) }

    // MARK: Message-me sheet (1.3.12)
    // New keys only. The sheet shows once per install, after a cancelled Apple sheet for the monthly trial.

    /// The sheet showed. `source` is the paywall that raised it. The install fact `paywall.messageSheet` = `1`
    /// joins later records (`firstPaid.monthly`, `purchase.lifetime.success`) to "saw the sheet".
    func messageSheetShown(source: Entitlements.PaywallSource) {
        bump("paywall.messageSheet.shown", userEvent: false, poseTwin: false)
        bump("paywall.messageSheet.shown.from.\(source.rawValue)", userEvent: false, poseTwin: false)
        setInstallFact("paywall.messageSheet", "1")
        trailAdd("paywall.messageSheet")
    }
    /// "Message Marshall" in the sheet was tapped (the paywall's own `paywall.link.support` counts it too).
    func messageSheetMessage() {
        bump("paywall.messageSheet.message", poseTwin: false)
        trailAdd("messageSheet.message")
    }
    /// The trial button in the sheet was tapped (Apple's sheet opens).
    func messageSheetTrial() {
        bump("paywall.messageSheet.trial", poseTwin: false)
        trailAdd("messageSheet.trial")
    }
    /// The sheet closed (swipe down) with no tap on either button.
    func messageSheetClosed() {
        bump("paywall.messageSheet.closed", userEvent: false, poseTwin: false)
        trailAdd("messageSheet.closed")
    }
    /// At the end of the first-run flow: was the feed under it already dealt?
    func onboardingFeedRevealed(mode: Mode, ready: Bool) {
        bump("onboarding.feedRevealed.\(mode.rawValue).\(ready ? "ready" : "loading")", userEvent: false)
    }
    func onboardingReplayFinished() { bump("onboardingReplay.finished") }
    /// One mapping for every photo-permission fact and field.
    nonisolated static func permissionName(_ status: PHAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "full"
        case .limited: return "limited"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "notAsked"
        @unknown default: return "other"
        }
    }
    /// The user answered iOS's "Allow access to your photos?" sheet this
    /// session. `photoPermissionAtStart` holds the permission at open,
    /// which is `notAsked` on a first run. These counts record the choice.
    func permissionAnswered(_ status: PHAuthorizationStatus, secondsToAnswer: Int) {
        let name = Self.permissionName(status)
        trailAdd("photos.\(name)")
        bump("photoPermission.\(name)"); bump("photoPermission.seconds", by: secondsToAnswer)
    }
    func accessAfterSettingsReturn(_ status: PHAuthorizationStatus) {
        set("photoPermissionAfterSettings", Self.permissionName(status))
    }
    func onboarding(_ step: String) { bump("onboarding.\(step)") }

    // Waiting
    func loadingTap(mode: Mode) { bump("loadingTaps.\(mode.rawValue)") }
    /// Time to the first post on screen. Counted only when the whole deal
    /// happened inside this foreground. A deal that began in an earlier
    /// session would otherwise include the time the app spent suspended,
    /// inflating the measurement.
    func firstDeal(mode: Mode, ms: Int) {
        guard current.facts["firstLoadMs.\(mode.rawValue)"] == nil else { return }
        guard Date().addingTimeInterval(-Double(ms) / 1000) >= current.startedAt else {
            bump("firstLoadSpannedSessions.\(mode.rawValue)"); return
        }
        set("firstLoadMs.\(mode.rawValue)", String(ms))
    }

    // Health
    func photoLoadFailed() { bump("photoLoadFailedCount") }
    func videoLoadFailed() { bump("videoLoadFailedCount") }
    func slowDownload() { bump("slowDownloadCount") }
    func stallsSoFar(_ count: Int) { set("mainThreadStallsOver250ms", String(count)) }

    /// Call once per session, with the current defaults, so the session
    /// counts each default once, not on every tap.
    func appOpened(cold: Bool, defaultTab: String, openMuted: Bool, liveDefaultOn: Bool, reminderOn: Bool, reminderHour: Int?) {
        beginSession(cold: cold)
        noteInstallChannel()
        if let stored = AppleAdsFacts.stored(in: defaults) { appleAdsFacts(stored) }
        for (key, value) in adFacts { set(key, value) }
        for (key, value) in installFacts { set(key, value) }
        // Every session of the install carries the trail so far (it is kept in its own
        // defaults key, not in `installFacts`, so an event does not rewrite that dictionary).
        if let line = onboardingTrailLine { set("onboarding.trail", line) }
        set("defaultTabSetting", defaultTab)
        set("openMutedSetting", openMuted ? "1" : "0")
        set("liveDefaultSetting", liveDefaultOn ? "1" : "0")
        set("dailyReminderSetting", reminderOn ? "1" : "0")
        if let reminderHour { set("dailyReminderHourSetting", String(reminderHour)) }
        // The album picker's Recent / Alphabetical choice.
        set("albumSort", UserDefaults.standard.string(forKey: "albumPicker.sortOrder") ?? "recent")
        set("keepsAlbumSetting", KeepsAlbum.shared.isOn ? "1" : "0")
        set("appIconSetting", AppIconChoice.current.rawValue)
        // Read only when `foldable` is `0`: on the Duo this setting does
        // nothing (SettingsView hides its own toggle there).
        set("leftHandedSetting", UserDefaults.standard.bool(forKey: "settings.leftHandedControls") ? "1" : "0")
        if let hour = reminderHour, reminderOn {
            let now = Calendar.current.component(.hour, from: Date())
            let apart = abs(now - hour)
            if min(apart, 24 - apart) <= 1 { bump("openedNearDailyReminder") }   // 23:30 vs a 00:00 reminder is near
        }
    }

    // MARK: - The session record

    struct Session: Codable {
        var install: String
        var id: String
        var startedAt: Date
        var endedAt: Date?
        var coldStart: Bool
        var app: String
        var ios: String
        var device: String
        var counts: [String: Int] = [:]
        var facts: [String: String] = [:]
        /// The time of the session's last save. This marks the end of a
        /// session the process did not get to close, such as a crash, a
        /// kill, or a dead battery.
        var lastSeenAt: Date?
        /// The exact library count, read once at the end of the session,
        /// in `flush`.
        var libraryCount: Int?
    }

    fileprivate(set) var current: Session
    /// The ad measurement facts of this process (`adsFact`), written into every new session.
    private var adFacts: [String: String] = [:]
    private var saveTask: Task<Void, Never>?
    private var firstActionAt: Date?
    /// The 5-second after-delete window: when it started, and in which
    /// feed. A swipe in the other feed after a mode switch still counts
    /// as this delete's outcome.
    private var lastDelete: (at: Date, mode: Mode)?
    /// The last counted event. `sessionSeconds - lastEventSeconds` gives
    /// the idle tail, such as a phone left on a stand with the screen
    /// never locked. A screen lock ends the session on its own.
    private var lastEventAt: Date?
    private var notificationTapAt: Date?
    private var gateShownAt: Date?
    /// The onboarding screen on show and when it appeared.
    private var onboardingScreenClock: (screen: OnboardingScreen, at: Date)?
    /// When the walk-through's Continue appeared (K3). Cleared at a session
    /// start like the screen clock.
    private var walkthroughEndAt: Date?
    /// What the onboarding store shows now (K4, K6-K10).
    private var onboardingContext: OnboardingUsageContext?
    /// The screen that was up when the app left (K7).
    private var onboardingAwaitingReturn: OnboardingScreen?
    /// The screen returned to and when (K8, K9).
    private var onboardingReturnClock: (screen: OnboardingScreen, at: Date)?
    /// The paywall visit's clock. `paywallTimed` is false for a visit by
    /// someone already unlocked. `paywallAwaitingReturn` is true from
    /// leaving the app until the next foreground (`beginSession`) or close.
    private var paywallClock: Date?
    private var paywallTimed = false
    private var paywallAwaitingReturn = false
    private var paywallLinkMarker: (name: PaywallLink, at: Date)?
    /// The source of the paywall visit in progress. Set by `paywallShown`, cleared when the visit closes.
    private var paywallSourceNow: Entitlements.PaywallSource?
    /// True once the app left with this visit's paywall up (K15 skips such a visit).
    private var paywallVisitLeftApp = false
    private var volumeObserver: NSObjectProtocol?
    private var pathMonitor: NWPathMonitor?
    /// False until the first `.active` of the process (see `beginSession`).
    private var sessionHasBegun = false
    /// When the current mode began, for seconds-per-mode.
    private var modeSince: Date?
    /// The current pose after the 1 s debounce. Stays across sessions
    /// in memory: nothing re-reports on a plain foreground with no
    /// change, so a session boundary must never reset this.
    private var committedPose: Pose?
    /// A new pose that has not yet held for 1 s.
    private var pendingPose: (pose: Pose, at: Date)?
    /// When the current pose (or the session) began, for
    /// seconds-per-pose.
    private var poseSince: Date?
    /// The pose the `@pose` twins attach to right now.
    private var poseNow: Pose? { pendingPose?.pose ?? committedPose }
    /// Reset to `false` by `beginSession`. True once this session's
    /// first `commitPose` has run — see `commitPose`'s own doc comment
    /// on the one, early, chance it gives to correct `startPose`.
    private var startPoseFinalized = false
    private var postsSeenSinceFilter = 0
    /// Posts seen so far this session, for `postsSeenBeforeFirstPaywall`. Unlike
    /// `postsSeenSinceFilter`, never reset by a filter change.
    private var postsSeenThisSession = 0
    /// How many times the paywall has been raised this session, for
    /// `paywall.shownInSession`.
    private var paywallShownThisSession = 0
    /// True while the paywall visit in progress is a hard one (1.3.3). Cleared when the visit closes.
    private var hardPaywallVisit = false
    /// True while the paywall visit in progress showed the numbers screen's band (1.3.12). `purchase` reads it. A close does
    /// NOT clear it, because the success of a sale runs after the close; `paywallShown` clears it at the next raise.
    private var savingsBandVisit = false
    private let defaults: UserDefaults
    /// Counts kept while no session was open (`countKept`). Also stored under `pendingCountsKey`.
    private var pendingCounts: [String: Int] = [:]
    private static let pendingCountsKey = "usage.pendingCounts"
    private static let currentKey = "usage.session.current"
    private static let installKey = "usage.install"
    private static let installedAtKey = "usage.installedAt"
    private static let sessionCountKey = "usage.sessionCount"        // sessions begun on this phone, ever
    private static let pendingKey = "usage.session.pending"   // finished, not yet uploaded
    private static let installFactsKey = "usage.installFacts"  // facts written into every session (F3, F4, F6)
    private static let firstsKey = "usage.firsts"             // e.g. "delete" maps to the day index of its first occurrence

    /// `defaults` is only for tests; the app uses `Usage.shared`.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let install = defaults.string(forKey: Self.installKey) ?? {
            let id = UUID().uuidString
            defaults.set(id, forKey: Self.installKey)
            defaults.set(Date(), forKey: Self.installedAtKey)
            return id
        }()
        // Close a session that a crash or a kill left open. Its end time
        // is `lastSeenAt`, not now, because the phone can stay off for a
        // long time.
        if let data = defaults.data(forKey: Self.currentKey),
           var stale = try? JSONDecoder().decode(Session.self, from: data), stale.endedAt == nil {
            let endedAt = stale.lastSeenAt ?? stale.startedAt
            stale.endedAt = endedAt
            stale.facts["endReason"] = "crashOrKill"
            stale.facts["sessionSeconds"] = String(Int(endedAt.timeIntervalSince(stale.startedAt)))
            Self.appendPending(stale, defaults: defaults)
        }
        current = Self.freshSession(install: install, cold: true)
        // `beginSession` replaces this session on the first `.active`. It
        // holds any event that occurs before then, such as a quick-action
        // launch.
        // Counts kept by an earlier process (renewals, refunds) join this session, which a cold
        // `beginSession` carries on.
        if let kept = defaults.dictionary(forKey: Self.pendingCountsKey) as? [String: Int] {
            pendingCounts = kept
            mergePendingCounts()
        }
    }

    private static func freshSession(install: String, cold: Bool) -> Session {
        let info = Bundle.main.infoDictionary
        let app = "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
        var systemInfo = utsname()
        uname(&systemInfo)
        let machine = withUnsafePointer(to: &systemInfo.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(validatingCString: $0) ?? "?" }
        }
        return Session(install: install, id: UUID().uuidString, startedAt: Date(), endedAt: nil, coldStart: cold,
                       app: app, ios: UIDevice.current.systemVersion, device: machine)
    }

    func beginSession(cold: Bool) {
        // A cold launch may already have counts from before the first
        // `.active`, such as a quick action or a notification tap. Those
        // counts belong to this session, so the code carries them forward
        // instead of ending them.
        var carried: (counts: [String: Int], facts: [String: String])?
        if current.endedAt == nil, cold, !sessionHasBegun {
            carried = (current.counts, current.facts)
        } else if current.endedAt == nil, !current.counts.isEmpty || !current.facts.isEmpty {
            endSession(by: "reopen")
        }
        current = Self.freshSession(install: current.install, cold: cold)
        if let carried { current.counts = carried.counts; current.facts = carried.facts }
        let beginning = Date()
        trailChange(at: beginning, ignoresReplay: false) { $0.sessionBegan(at: beginning) }
        // A cold first launch shows the first onboarding screen (or a gate)
        // before the first `.active`, so the clocks started in the carried
        // provisional session. Keep them there. Clearing them lost
        // `gateScreen.welcome.seconds` on every cold first launch. Any other
        // session start still clears them: the seconds count only when a
        // screen is shown and left in the same session.
        let keepClocks = carried != nil
        mergePendingCounts()
        sessionHasBegun = true
        firstActionAt = nil
        lastEventAt = nil
        notificationTapAt = nil
        if !keepClocks {
            gateShownAt = nil
            onboardingScreenClock = nil
            walkthroughEndAt = nil
        }
        lastDelete = nil
        postsSeenSinceFilter = 0
        postsSeenThisSession = 0
        paywallShownThisSession = 0
        modeSince = Date()
        // The paywall was still up when the app left: count the return and
        // start a new clock. Not reset above, since the visit spans sessions.
        // K7: the same onboarding screen is still up after a return.
        onboardingReturnClock = nil
        if let awaiting = onboardingAwaitingReturn, awaiting == onboardingContext?.screen {
            bump("onboarding.screen.\(awaiting.rawValue).returnedTo", userEvent: false)
            onboardingReturnClock = (awaiting, Date())
        }
        onboardingAwaitingReturn = nil
        if paywallAwaitingReturn {
            paywallAwaitingReturn = false
            paywallLinkMarker = nil
            paywallClock = Date()
            bump("paywall.returnedTo", userEvent: false)
            if let source = paywallSourceNow { bump("paywall.returnedTo.from.\(source.rawValue)", userEvent: false) }
        }
        startPoseFinalized = false
        // Does not reset `committedPose`: no host reports again on a
        // foreground with no change, so the pose from before this
        // session still holds until something actually differs. A pose
        // that was still waiting on its 1 s debounce when the app
        // backgrounded is adopted now, with no transition bump — the
        // debounce itself was never a real transition, and dropping it
        // here would otherwise lose it outright.
        if let pending = pendingPose { committedPose = pending.pose; pendingPose = nil }
        poseSince = Date()
        // The pose this session started in, for "session length by
        // start pose" — provisional. On a true cold launch no host has
        // reported a pose yet (`committedPose` is still nil);
        // `poseReported`'s own first-report branch sets this fact
        // instead, once one arrives. Otherwise this is the pose carried
        // over from before the app backgrounded, which may already be
        // stale (the phone can fold, or rotate, while the screen is
        // off) — `commitPose`'s own `startPoseFinalized` check
        // overwrites it with the real pose if a correction lands within
        // the first couple of seconds.
        if let committedPose { current.facts["startPose"] = committedPose.rawValue }
        // Read again at `endSession`, in case `seenFoldable` latches
        // true partway through the session (the first-ever Duo launch).
        current.facts["foldable"] = DuoLayout.seenFoldable ? "1" : "0"
        mode = AppModeStore.shared.mode == .photos ? .photos : .videos
        current.facts["startHour"] = String(Calendar.current.component(.hour, from: Date()))
        current.facts["startWeekday"] = String(Calendar.current.component(.weekday, from: Date()))
        current.facts["utcOffsetMinutes"] = String(TimeZone.current.secondsFromGMT() / 60)
        // The time zone identifier (for example America/Chicago) is the
        // most specific location the app can know without a location
        // prompt, which it never asks for.
        current.facts["timeZone"] = TimeZone.current.identifier
        current.facts["daysSinceInstall"] = String(Self.daysSinceInstall(defaults: defaults))
        // 0 on the very first session of this phone, like
        // `daysSinceInstall`. The report script divides other counts by
        // this one to compute rates.
        let before = defaults.integer(forKey: Self.sessionCountKey)
        defaults.set(before + 1, forKey: Self.sessionCountKey)
        current.facts["sessionsBefore"] = String(before)
        current.facts["openedFromNotification"] = current.facts["openedFromNotification"] ?? "0"   // always written, like every other flag
        current.facts["lowPowerAtStart"] = ProcessInfo.processInfo.isLowPowerModeEnabled ? "1" : "0"
        // An iPad in compatibility mode reports the `.phone` idiom
        // (`DuoLayout`'s own `.regularPhone`), so this reads the real
        // machine id in `device` instead.
        current.facts["runsOn"] = Self.runsOn(device: current.device)
        current.facts["reduceMotion"] = UIAccessibility.isReduceMotionEnabled ? "1" : "0"
        current.facts["textSize"] = UIApplication.shared.preferredContentSizeCategory.rawValue.replacingOccurrences(of: "UICTContentSizeCategory", with: "")
        current.facts["darkModeSetting"] = UITraitCollection.current.userInterfaceStyle == .dark ? "1" : "0"
        current.facts["language"] = Locale.preferredLanguages.first.map { String($0.prefix(2)) } ?? "?"
        current.facts["country"] = Locale.current.region?.identifier ?? "?"
        // The network path at the start of the session, plus any change
        // during it. Signal strength has no public API and is not read.
        startNetworkWatch()
        // Volume and the audio route. The ring/silent switch has no
        // public API and is not guessed at. AVFoundation and PhotoKit
        // reads happen off the main actor and merge into the session when
        // they return.
        let sessionID = current.id
        Task.detached(priority: .utility) {
            let free = Self.freeSpaceGB()
            let audio = AVAudioSession.sharedInstance()
            let volume = String(format: "%.2f", audio.outputVolume)
            let route = Self.routeName(audio.currentRoute)
            let permission = Self.permissionName(PHPhotoLibrary.authorizationStatus(for: .readWrite))
            await MainActor.run {
                let me = Usage.shared
                guard me.current.id == sessionID, me.current.endedAt == nil else { return }
                me.current.facts["volumeAtStart"] = volume
                me.current.facts["audioRouteAtStart"] = route
                me.current.facts["photoPermissionAtStart"] = permission
                me.current.facts["freeSpaceGBAtStart"] = free
                me.markDirty()
            }
        }
        volumeObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil) { _ in
            let route = Self.routeName(AVAudioSession.sharedInstance().currentRoute)   // off main: the queue is nil
            Task { @MainActor in
                let me = Usage.shared
                guard me.current.endedAt == nil else { return }
                let last = me.current.facts["audioRouteAtEnd"] ?? me.current.facts["audioRouteAtStart"]
                guard last != route else { return }
                me.bump("audioRouteChanges", userEvent: false)
                me.current.facts["audioRouteAtEnd"] = route   // `audioRouteAtStart` stays what it was
            }
        }
        markDirty()
    }

    func endSession(by: String) {
        guard current.endedAt == nil else { return }
        let ending = Date()
        trailChange(at: ending, ignoresReplay: false) { $0.sessionEnded(at: ending) }
        persistTrail()
        creditModeSeconds()
        // If a pose is pending, commit it at its own start time first —
        // otherwise the next session starts on an old pose. Then credit
        // whichever pose is now committed for the rest of the session.
        // `notifyObserver: false`: the page registered in `foldObserver`
        // belongs to this ending session, and a fold measurement must
        // never run past the session boundary into the next one.
        if let pending = pendingPose { commitPose(pending.pose, at: pending.at, notifyObserver: false) }
        creditPoseSeconds()
        // Read at the end of the session: on the first Duo launch the
        // flag is set only after the first frame.
        current.facts["foldable"] = DuoLayout.seenFoldable ? "1" : "0"
        if let volumeObserver { NotificationCenter.default.removeObserver(volumeObserver) }
        volumeObserver = nil
        pathMonitor?.cancel()
        pathMonitor = nil
        // A session that ended before `appOpened` runs gets the channel here, when it is known.
        if current.facts["installChannel"] == nil {
            #if DEBUG
            set("installChannel", "debug")
            #else
            if let channel = InstallChannelResolver.live.cached { set("installChannel", channel) }
            #endif
        }
        current.endedAt = Date()
        current.facts["endReason"] = by
        current.facts["sessionSeconds"] = String(Int(current.endedAt!.timeIntervalSince(current.startedAt)))
        if let firstActionAt {
            current.facts["secondsToFirstAction"] = String(Int(firstActionAt.timeIntervalSince(current.startedAt)))
        }
        if let lastEventAt {
            current.facts["lastEventSeconds"] = String(Int(lastEventAt.timeIntervalSince(current.startedAt)))
        }
        if let notificationTapAt, let firstActionAt, firstActionAt > notificationTapAt {
            current.facts["notificationToFirstAction"] = String(Int(firstActionAt.timeIntervalSince(notificationTapAt)))
        }
        Self.appendPending(current, defaults: defaults)
        isDirty = false   // nothing may re-save the ended session as "current"
        defaults.removeObject(forKey: Self.currentKey)
        saveTask?.cancel()   // stop the 2 s save loop with the session; `markDirty` starts a new one
        saveTask = nil
    }

    private func noteFirstAction() { if firstActionAt == nil { firstActionAt = Date() } }

    /// Records the days from install to a first event, once ever, as a
    /// fact on the session where it happened.
    private func firstEver(_ what: String) {
        guard current.endedAt == nil else { return }   // a sealed session cannot take the fact; do not stamp the first either
        var firsts = defaults.dictionary(forKey: Self.firstsKey) as? [String: Int] ?? [:]
        guard firsts[what] == nil else { return }
        let days = Self.daysSinceInstall(defaults: defaults)
        firsts[what] = days
        defaults.set(firsts, forKey: Self.firstsKey)
        current.facts["daysToFirst.\(what)"] = String(days)
        markDirty()
    }

    private static func daysSinceInstall(defaults: UserDefaults) -> Int {
        let at = defaults.object(forKey: installedAtKey) as? Date ?? Date()
        return Calendar.current.dateComponents([.day], from: at, to: Date()).day ?? 0
    }

    /// `mac` for Mac (Designed for iPad / Apple silicon), `iPadCompat`
    /// for an iPad running the iPhone app in compatibility mode,
    /// `iPhone` for the model this file otherwise assumes throughout,
    /// `other` for anything else.
    nonisolated private static func runsOn(device: String) -> String {
        if ProcessInfo.processInfo.isiOSAppOnMac { return "mac" }
        if device.hasPrefix("iPad") { return "iPadCompat" }
        if device.hasPrefix("iPhone") { return "iPhone" }
        return "other"
    }

    /// A count that keeps the biggest value seen this session, not a sum.
    private func raise(_ key: String, to n: Int) {
        guard current.endedAt == nil else { return }
        current.counts[key] = max(current.counts[key] ?? 0, n)
        lastEventAt = Date()
        markDirty()
    }

    /// Pass `userEvent: false` for something the phone did on its own,
    /// such as a Wi-Fi drop or a route change. It still counts, but it is
    /// not the user being active.
    ///
    /// Pass `poseTwin: false` for a key that is already specific to a
    /// pose (one of this feature's own pose-named keys): writing a twin
    /// of it would be redundant. Every other user event, on the Duo,
    /// also writes `<key>@<poseNow>` — a regular iPhone's `poseNow` is
    /// always `.phone`, so it never gets a twin and its record size
    /// never changes.
    ///
    /// `by` is `nil` for a real, single, 1-step user event — the only
    /// kind that ever gets a twin. A call that passes an explicit `by`
    /// is always a total (bytes, seconds, a count of many items), never
    /// one user action, so it is excluded from twinning outright, even
    /// on the rare total that happens to equal 1 — `n == 1` alone
    /// cannot tell a real single event apart from a total of exactly 1.
    fileprivate func bump(_ key: String, by n: Int? = nil, userEvent: Bool = true, poseTwin: Bool = true) {
        guard current.endedAt == nil else { return }   // an ended session is sealed
        current.counts[key, default: 0] += n ?? 1
        if userEvent { lastEventAt = Date() }
        if poseTwin, userEvent, n == nil, let poseNow, poseNow != .phone,
           !key.hasPrefix("deleted."), !key.hasPrefix("shareTargetRaw.") {
            current.counts["\(key)@\(poseNow.rawValue)", default: 0] += 1
        }
        markDirty()
    }

    /// Where this copy of the app came from: `appStore`, `testFlight`
    /// (StoreKit's sandbox), `debug` (a Debug build run from Xcode), or
    /// `unknown` when StoreKit cannot say. A failed read is tried again in the
    /// same launch (see `InstallChannelResolver`); the later answer is written
    /// to the session that is current then. Never uses `AppTransaction.refresh()`.
    private func noteInstallChannel() {
        #if DEBUG
        set("installChannel", "debug")
        #else
        InstallChannelResolver.live.start { [weak self] channel in
            self?.set("installChannel", channel)
        }
        #endif
    }

    private func unset(_ key: String) {
        guard current.endedAt == nil, current.facts[key] != nil else { return }
        current.facts.removeValue(forKey: key)
        markDirty()
    }

    private func set(_ key: String, _ value: String) {
        guard current.endedAt == nil else { return }
        current.facts[key] = value
        markDirty()
    }

    /// True when the session has changed since the last save.
    private var isDirty = false
    // Use one long-lived loop and a dirty flag, not a task per bump. A
    // task per bump can allocate twice per page during a fast scroll,
    // which adds avoidable overhead. Encoding the small session struct
    // costs microseconds. The write itself runs on UserDefaults' own
    // background queue.
    fileprivate func markDirty() {
        isDirty = true
        guard saveTask == nil else { return }
        saveTask = Task { @MainActor [weak self] in
            var tick = 0
            while let self, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { break }
                tick += 1
                // Save every 30 s even when idle, so `lastSeenAt` limits
                // the length of a crashed session. A ten-minute video with
                // no tap then counts as ten minutes, not zero.
                if self.isDirty || tick % 15 == 0 { self.isDirty = false; self.saveNow() }
            }
        }
    }

    private func saveNow() {
        guard current.endedAt == nil else { return }
        current.lastSeenAt = Date()
        persistTrail()
        if let data = try? JSONEncoder().encode(current) {
            defaults.set(data, forKey: Self.currentKey)
        }
    }

    private static func appendPending(_ session: Session, defaults: UserDefaults) {
        var list = (defaults.data(forKey: pendingKey)).flatMap { try? JSONDecoder().decode([Session].self, from: $0) } ?? []
        list.append(session)
        if list.count > 60 { list.removeFirst(list.count - 60) }   // keep at most 60 sessions, so the queue stays bounded on a phone that can never upload
        if let data = try? JSONEncoder().encode(list) { defaults.set(data, forKey: pendingKey) }
    }

    // MARK: - Upload

    /// The iCloud container, matching `Cloudfull.entitlements`. `nil`
    /// turns uploads off.
    ///
    /// This is a plain constant because an `INFOPLIST_KEY_` for a custom
    /// key is silently dropped by Xcode's generated Info.plist, and
    /// `SecTask` is macOS-only.
    ///
    /// Only the official app (bundle ID `com.cloudfull.app`) uploads. A fork
    /// with a different bundle ID has no access to this container, and
    /// `CKContainer(identifier:)` stops the app for a container it cannot use.
    static let containerID: String? = Bundle.main.bundleIdentifier == "com.cloudfull.app" ? "iCloud.com.cloudfull.app" : nil

    /// Called when the app goes to the background. Ends the session,
    /// queues it, and uploads everything queued, off the main actor.
    /// A failure is silent. The next call tries again, so a phone that is
    /// not signed in to iCloud never uploads.
    func flush() {
        // The `left` token is stamped now, at the background moment, not after the
        // detached reads below (`endSession` adds none then). Written to disk at once.
        let leaving = Date()
        trailChange(at: leaving, ignoresReplay: false) { $0.sessionEnded(at: leaving) }
        persistTrail()
        paywallLeftApp()   // before the session is sealed below
        onboardingLeftApp()
        #if DEBUG
        stallsSoFar(MainThreadWatchdog.shared.stallCount)
        #endif
        // Free space at the end lives in `facts`, at both start and end,
        // not as a field. Dropping it later then needs no schema change.
        // Then the code seals and sends the session.
        //
        // Claim the background task here, before the off-main reads. The
        // PhotoKit count and the upload must finish in the time iOS
        // grants. If they do not, the next launch records the session as
        // `crashOrKill`.
        let bgBox = BackgroundTaskBox()
        bgBox.id = UIApplication.shared.beginBackgroundTask(withName: "usage-flush") {
            bgBox.end()
            Task { @MainActor in Usage.shared.uploadTask?.cancel(); Usage.shared.uploadTask = nil }
        }
        let sessionID = current.id
        Task.detached(priority: .userInitiated) {
            let free = Self.freeSpaceGB()
            let count = Self.libraryCount()   // exact, at the end of the session, after this session's deletes
            await MainActor.run {
                let me = Usage.shared
                // Only the session that was current when the app left the
                // foreground gets sealed here. If the user returned first,
                // a new session already exists, and this must not end it.
                if me.current.id == sessionID, me.current.endedAt == nil {
                    me.current.facts["freeSpaceGBAtEnd"] = free
                    me.current.libraryCount = count
                    me.endSession(by: "background")
                }
                me.uploadPending(reusing: bgBox)
            }
        }
    }

    /// Sends every queued session. Called on background, after the
    /// session ends, and on foreground, so a send that iOS cut short
    /// retries while the app is awake.
    ///
    /// Pass `reusing` when `flush` already holds a background task. A
    /// foreground retry with no existing task claims its own.
    func uploadPending(reusing existing: BackgroundTaskBox? = nil) {
        #if targetEnvironment(simulator)
        existing?.end()
        return
        #else
        guard let containerID = Self.containerID,
              ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { existing?.end(); return }
        // Only one upload loop runs at a time. Cancel a loop that iOS
        // suspended, and start a new one. A duplicate save of the same
        // record id is usually safe because of `.allKeys`; `isAlreadySaved`
        // below covers the rare conflict `.allKeys` does not, when the
        // cancelled loop's save already landed.
        uploadTask?.cancel()
        guard let data = defaults.data(forKey: Self.pendingKey),
              let sessions = try? JSONDecoder().decode([Session].self, from: data), !sessions.isEmpty else { existing?.end(); return }
        #if DEBUG
        DiagnosticsLog.shared.log("Usage", "upload_begin_\(sessions.count)")
        #endif
        // iOS grants only a few seconds after backgrounding. Ask for that
        // time explicitly. End the task in the expiration handler: iOS
        // kills an app that ignores expiration, with the code 0x8badf00d.
        let bgBox = existing ?? BackgroundTaskBox()
        if existing == nil {
            bgBox.id = UIApplication.shared.beginBackgroundTask(withName: "usage-upload") {
                bgBox.end()
                Task { @MainActor in Usage.shared.uploadTask?.cancel(); Usage.shared.uploadTask = nil }
            }
        }
        let token = UUID()
        uploadToken = token
        uploadTask = Task.detached(priority: .userInitiated) { [sessions] in
            defer { bgBox.end() }
            // A session that ended without `flush`, such as after a reopen
            // or a crash, has no library count. Use one read here as its
            // value.
            let fallback = sessions.contains { $0.libraryCount == nil } ? Self.libraryCount() : nil
            let db = CKContainer(identifier: containerID).publicCloudDatabase
            var uploaded: [String] = []
            for session in sessions {
                let record = CKRecord(recordType: "UsageSession", recordID: CKRecord.ID(recordName: session.id))
                record["installId"] = session.install
                record["startedAt"] = session.startedAt
                record["endedAt"] = session.endedAt ?? session.startedAt
                record["coldStart"] = session.coldStart ? 1 : 0   // CloudKit has no Bool: 0/1
                // 4 marks a session that carries pose data (`secondsInPose.*`,
                // `poseChange.*`, the `@pose` twins). No new CloudKit field,
                // no Production schema deploy.
                record["schema"] = 4
                record["app"] = session.app
                record["ios"] = session.ios
                record["device"] = session.device
                record["libraryCount"] = session.libraryCount ?? fallback ?? -1   // exact count, or -1 when never read
                // Store the values that the report groups rows by as
                // CloudKit fields. Store all other values in the `counts`
                // and `facts` JSON strings.
                record["sessionSeconds"] = Int(session.facts["sessionSeconds"] ?? "") ?? Int((session.endedAt ?? session.startedAt).timeIntervalSince(session.startedAt))
                record["daysSinceInstall"] = Int(session.facts["daysSinceInstall"] ?? "") ?? -1
                record["country"] = session.facts["country"] ?? "?"
                record["photoPermissionAtStart"] = session.facts["photoPermissionAtStart"] ?? "?"
                record["endReason"] = session.facts["endReason"] ?? "?"
                if let counts = try? JSONEncoder().encode(session.counts) { record["counts"] = String(decoding: counts, as: UTF8.self) }
                // A fact already promoted to a field above is not repeated in the JSON string.
                var blobFacts = session.facts
                for key in Self.promotedFacts { blobFacts.removeValue(forKey: key) }
                if let facts = try? JSONEncoder().encode(blobFacts) { record["facts"] = String(decoding: facts, as: UTF8.self) }
                let op = CKModifyRecordsOperation(recordsToSave: [record])
                op.savePolicy = .allKeys
                op.qualityOfService = .userInitiated
                op.configuration.timeoutIntervalForRequest = 20
                let outcome: UploadOutcome = await withCheckedContinuation { cont in
                    op.modifyRecordsResultBlock = { result in
                        switch result {
                        case .success:
                            #if DEBUG
                            DiagnosticsLog.shared.log("Usage", "upload_ok_\(session.id.prefix(8))_counts_\(session.counts.count)")
                            #endif
                            cont.resume(returning: .sent)
                        case .failure(let error):
                            #if DEBUG
                            DiagnosticsLog.shared.log("Usage", "upload_failed_\(session.id.prefix(8))_\((error as NSError).code)_\(error.localizedDescription.replacingOccurrences(of: " ", with: "_"))")
                            #endif
                            if Self.isAlreadySaved(error) {
                                #if DEBUG
                                DiagnosticsLog.shared.log("Usage", "upload_already_on_server_\(session.id.prefix(8))")
                                #endif
                                cont.resume(returning: .sent)
                            } else {
                                cont.resume(returning: Self.isPermanent(error) ? .rejected : .retryLater)
                            }
                        }
                    }
                    db.add(op)
                }
                // Record success before the cancellation check. Another
                // loop's start can cancel this one right after this save
                // finishes; the session must still count as uploaded
                // instead of sitting in the pending queue forever.
                if outcome == .sent || outcome == .rejected {
                    uploaded.append(session.id)   // either sent, or rejected for good and dropped rather than retried forever
                }
                if Task.isCancelled { break }
                if outcome == .retryLater { break }   // keep order; retry the rest next time
            }
            // Runs after a `break` too, so a cancelled loop still reports
            // every session it finished uploading before the cancellation.
            await MainActor.run {
                Usage.shared.noteUploaded(uploaded)
                if Usage.shared.uploadToken == token { Usage.shared.uploadTask = nil }
            }
        }
        #endif
    }

    fileprivate var uploadTask: Task<Void, Never>?
    /// Identifies which loop owns `uploadTask`, so a cancelled loop
    /// cannot clear its replacement's handle.
    private var uploadToken = UUID()

    private enum UploadOutcome { case sent, rejected, retryLater }

    /// True for an error that CloudKit returns every time for the same
    /// record. Examples are a schema mismatch, a record that is too big,
    /// and a bad container. The next call retries any other error, such
    /// as a network failure, a quota limit, or no iCloud sign-in.
    /// Treating a permanent error as retryable would let one bad record
    /// block the whole queue forever.
    nonisolated private static func isPermanent(_ error: Error) -> Bool {
        guard let ck = error as? CKError else { return false }
        switch ck.code {
        case .invalidArguments, .serverRejectedRequest, .limitExceeded, .badContainer, .badDatabase, .missingEntitlement, .constraintViolation:
            return true
        default:
            return false
        }
    }

    /// True for the save conflict CloudKit returns when this exact record
    /// id was already written, most often by a loop this loop's own start
    /// just cancelled (see `uploadTask?.cancel()` above). A session's
    /// record id is a UUID minted once for that session, so a create
    /// conflict on it can only mean an earlier save already landed; there
    /// is no update case to confuse it with. The app cannot confirm this
    /// by fetching the record instead: the public database's schema grants
    /// no `READ` role, so a fetch always comes back `.unknownItem`,
    /// indistinguishable from "does not exist". Left untreated, this one
    /// conflict blocks the whole queue forever, because `isPermanent`
    /// returns false for it and every retry hits the same conflict again.
    nonisolated private static func isAlreadySaved(_ error: Error) -> Bool {
        guard let ck = error as? CKError, ck.code.rawValue == 23 else { return false }
        return ck.localizedDescription.contains("CAS failed")
    }

    /// Facts that are also real CloudKit fields. Write each one once, as
    /// a field, and remove it from the facts JSON string.
    private static let promotedFacts: Set<String> = ["sessionSeconds", "daysSinceInstall", "country", "photoPermissionAtStart", "endReason"]

    /// Ends a background task exactly once, from any thread.
    final class BackgroundTaskBox: @unchecked Sendable {
        var id: UIBackgroundTaskIdentifier = .invalid
        private let lock = NSLock()
        func end() {
            lock.lock(); let id = self.id; self.id = .invalid; lock.unlock()
            guard id != .invalid else { return }
            Task { @MainActor in UIApplication.shared.endBackgroundTask(id) }
        }
    }

    private func noteUploaded(_ ids: [String]) {
        guard !ids.isEmpty, let data = defaults.data(forKey: Self.pendingKey),
              var list = try? JSONDecoder().decode([Session].self, from: data) else { return }
        list.removeAll { ids.contains($0.id) }
        if let data = try? JSONEncoder().encode(list) { defaults.set(data, forKey: Self.pendingKey) }
    }

    /// Free space in GB, rounded to one decimal place, for the Settings
    /// row and the session. Runs off main. Reads the home volume's
    /// available capacity for important usage.
    nonisolated static func freeSpaceGB() -> String {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        guard let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let free = values.volumeAvailableCapacityForImportantUsage else { return "?" }
        return String(format: "%.1f", Double(free) / 1_000_000_000)
    }

    // MARK: - Library size

    /// Exact library count. Runs off main. A fetch result's `count` does
    /// not enumerate the library.
    nonisolated private static func libraryCount() -> Int? {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else { return nil }
        return PHAsset.fetchAssets(with: PHFetchOptions()).count
    }


    private func startNetworkWatch() {
        pathMonitor?.cancel()
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { path in
            let name: String
            if path.status != .satisfied { name = "none" }
            else if path.usesInterfaceType(.wifi) { name = "wifi" }
            else if path.usesInterfaceType(.cellular) { name = Self.radioName() }
            else if path.usesInterfaceType(.wiredEthernet) { name = "wired" }
            else { name = "other" }
            let expensive = path.isExpensive, constrained = path.isConstrained
            Task { @MainActor in
                let me = Usage.shared
                guard me.current.endedAt == nil else { return }
                if me.current.facts["networkAtStart"] == nil {
                    me.current.facts["networkAtStart"] = name
                    me.current.facts["networkExpensive"] = expensive ? "1" : "0"
                    me.current.facts["lowDataMode"] = constrained ? "1" : "0"
                } else if (me.current.facts["networkAtEnd"] ?? me.current.facts["networkAtStart"]) != name {
                    // The monitor fires on every small path change. Only a
                    // change of kind, such as wifi to LTE or LTE to none,
                    // counts as a change here.
                    me.bump("networkChanges", userEvent: false)
                    me.current.facts["networkAtEnd"] = name
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "com.cloudfull.usage.network", qos: .utility))
        pathMonitor = monitor
    }

    /// Returns 5G, LTE, 3G, 2G, or "cell" for the current data radio.
    /// iOS 16 removed the carrier name. No public API gives signal bars.
    nonisolated private static func radioName() -> String {
        guard let radio = CTTelephonyNetworkInfo().serviceCurrentRadioAccessTechnology?.values.first else { return "cell" }
        switch radio {
        case CTRadioAccessTechnologyNR, CTRadioAccessTechnologyNRNSA: return "5G"
        case CTRadioAccessTechnologyLTE: return "LTE"
        case CTRadioAccessTechnologyWCDMA, CTRadioAccessTechnologyHSDPA, CTRadioAccessTechnologyHSUPA: return "3G"
        case CTRadioAccessTechnologyEdge, CTRadioAccessTechnologyGPRS: return "2G"
        default: return "cell"
        }
    }

    nonisolated private static func routeName(_ route: AVAudioSessionRouteDescription) -> String {
        guard let port = route.outputs.first?.portType else { return "?" }
        switch port {
        case .builtInSpeaker: return "speaker"
        case .headphones: return "wired"
        case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP: return "bluetooth"
        case .airPlay: return "airplay"
        case .carAudio: return "car"
        default: return port.rawValue
        }
    }

}

/// The onboarding flow reports to the usage record through this one mapping.
extension Usage: OnboardingAnalyticsSink {
    func contextChanged(_ context: OnboardingUsageContext) {
        onboardingContext = context
        // A return clock for a screen that is gone no longer applies.
        if let clock = onboardingReturnClock, clock.screen != context.screen { onboardingReturnClock = nil }
    }
    func flowVersionDecided(_ version: String) {
        setInstallFact("onboardingFlowVersion", version)
    }

    func track(_ event: OnboardingAnalyticsEvent) {
        if case .completed = event {
            trailChange { $0.completed(at: Date()) }
        } else if let word = OnboardingTrail.word(for: event) {
            let now = Date()
            trailChange(starts: OnboardingTrail.starts(with: event), at: now) { $0.add(word, at: now) }
        }
        switch event {
        case .screenShown(let screen): onboardingScreenShown(screen)
        case .screenLeft(let screen, let button): onboardingScreenLeft(screen, via: button)
        case .autoSkipped(let screen): onboardingAutoSkipped(screen)
        case .closedByUnlock(let screen): onboardingClosedByUnlock(screen)
        case .postPhotosStarted: onboarding("shown")
        case .resumed: onboarding("resumed")
        case .completed: onboarding("completed")
        case .replayFinished: onboardingReplayFinished()
        case .hardGateReplay: bump("onboarding.replay", userEvent: false, poseTwin: false)
        case .moneyPartFailOpen: setInstallFact("onboardingPaywallResult", "failOpen")
        case .walkthroughVideosFound(let v): set("walkthrough.videosFound", v.rawValue)
        case .walkthroughStep(let step): onboardingWalkthroughStep(step)
        case .walkthroughTap(let step): bump("onboarding.walkthrough.tapDuringPlay.\(step.rawValue)")
        case .walkthroughMediaFailed: bump("onboarding.walkthrough.mediaFailed", userEvent: false)
        case .walkthroughShareOpened: bump("onboarding.walkthrough.shareOpened", userEvent: false)
        case .walkthroughShare(let target): bump("onboarding.walkthrough.share.\(target.rawValue)")
        case .walkthroughStartMs(let ms): set("walkthrough.startMs", String(max(0, ms)))
        case .walkthroughSecondsToEnd(let n): set("walkthrough.secondsToEnd", String(max(0, n)))
        case .resumedAt(let stage): bump("onboarding.resumedAt.\(stage.rawValue)", userEvent: false)
        case .walkthroughSkip(let step):
            bump("onboarding.walkthrough.skip")
            bump("onboarding.walkthrough.skipAt.\(step?.rawValue ?? "none")", userEvent: false)
        case .walkthroughSkipSeconds(let n): set("onboarding.walkthrough.skipSeconds", String(max(0, n)))
        case .walkthroughShareLinkShown: bump("onboarding.walkthrough.shareLink.shown", userEvent: false)
        case .walkthroughShareLinkTap: bump("onboarding.walkthrough.shareLink.tap")
        case .walkthroughCountTimedOut: bump("walkthrough.countTimedOut", userEvent: false)
        case .walkthroughCountMs(let ms): set("walkthrough.countMs", String(max(0, ms)))
        case .notificationSettingsOpened: bump("onboarding.notifications.openedSettings", userEvent: false)
        case .notificationAllowedFromSettings: bump("onboarding.notifications.allowedFromSettings", userEvent: false)
        case .walkthroughRecount(let found):
            bump("walkthrough.recount", userEvent: false)
            bump("walkthrough.recountFound.\(found.rawValue)", userEvent: false)
        case .savingsDue(let outcome, let replay): savingsDue(outcome, replay: replay)
        case .savingsStartSaving(let years, let replay): savingsStartSaving(years: years, replay: replay)
        case .savingsYears(let years): savingsYears(years)
        case .savingsEstimateMs(let ms): savingsEstimateMs(ms)
        case .savingsEstimateTimedOut: savingsEstimateTimedOut()
        case .savingsEstimateFewSamples: savingsEstimateFewSamples()
        }
    }
}
