//
//  StreakViews.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Combine
import SwiftUI
import UIKit

// MARK: - Words

/// The words of the streak and the screens after Empty Bin. The English text is the catalog key.
enum StreakCopy {
    static func daysInARow(_ days: Int) -> String {
        String(localized: "\(days) days in a row", comment: "Streak: the number of days in a row. Plural by number: one is '1 day in a row'.")
    }
    static func daysInARowBang(_ days: Int) -> String {
        String(localized: "\(days) days in a row!", comment: "Streak title on a big day. Plural by number.")
    }
    static func daysInARowLabel(_ days: Int) -> String {
        days == 1
            ? String(localized: "day in a row", comment: "Small label under the big streak number when the streak is 1 day.")
            : String(localized: "days in a row", comment: "Small label under the big streak number.")
    }
    static func daysLabel(_ days: Int) -> String {
        String(localized: "\(days) days", comment: "Best streak in Settings, for example '30 days'. Plural by number.")
    }
    static var startsToday: String { String(localized: "Your streak starts today!", comment: "Streak pill on the first day.") }
    static var bestStreak: String { String(localized: "This is your best streak.", comment: "Streak screen: the streak is the longest so far.") }
    static func bestStreakIs(_ days: Int) -> String {
        String(localized: "Your best streak is \(days) days.", comment: "Streak screen: the best streak so far. Plural by number.")
    }
    static func clearedSoFar(_ size: String) -> String {
        String(localized: "You have cleared \(size) so far.", comment: "Streak screen: all the space cleared with Empty Bin. The size is for example '40 GB'.")
    }
    static func comeBack(day: Int) -> String {
        String(localized: "Come back tomorrow for day \(day)", comment: "Streak screen: the number is the next day of the streak.")
    }
    static var welcomeBack: String { String(localized: "Welcome back!", comment: "Streak screen after a missed day.") }
    static var newStreak: String { String(localized: "A new streak starts today", comment: "Streak screen after a missed day: a new streak begins.") }
    static var letsGo: String { String(localized: "Let's go", comment: "Button on the welcome back screen.") }
    static var keepGoing: String { String(localized: "Keep going") }
    static var share: String { String(localized: "Share") }
    static var savedAllTime: String { String(localized: "saved all time", comment: "Settings top card: small line under the total storage the person saved. The size is a separate big number.") }
    /// The leading text of the best streak bar in the Settings top card, for example "Best streak: 30 days".
    static func bestLine(_ days: Int) -> String {
        String(localized: "Best streak: \(daysLabel(days))", comment: "Settings top card: the longest streak. The value is like '30 days'.")
    }
    static var bestYet: String { String(localized: "Your best streak yet!", comment: "Settings top card: text under the bar when the streak now is the best one so far.") }
    static func daysToGo(_ days: Int) -> String {
        String(localized: "\(days) days to go", comment: "Settings top card: text under the bar, days left to reach the best streak, for example '18 days to go'. Plural by number.")
    }
    static var streakReminder: String { String(localized: "Streak reminder", comment: "Settings switch for the streak reminder notification.") }
    static func iCleared(_ size: String) -> String {
        String(localized: "I cleared \(size.withNoBreakSpaces)!", comment: "Text on the picture that people share after Empty Bin. The size is for example '12 GB'.")
    }
}

// MARK: - Parts

/// The bolt of the streak. Sky on white, navy on sky. Never yellow.
struct StreakBolt: View {
    var size: CGFloat
    var color: Color = OnboardingStyle.sky

    var body: some View {
        Image(systemName: "bolt.fill")
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(color)
            .accessibilityHidden(true)
    }
}

/// The white card with the bolt, the big number and a small line under it (screens 3 to 5, 9 and 10).
struct StreakNumberCard: View {
    let number: Int
    let caption: String
    var identifier: String = "streak_card"
    @Environment(\.onboardingCompact) private var compact
    @ScaledMetric(relativeTo: .largeTitle) private var scale: CGFloat = 1

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 6) {
                StreakBolt(size: (compact ? 36 : 44) * scale)
                Text(number.formatted())
                    .font(.system(size: (compact ? 46 : 56) * scale, weight: .black))
                    .tracking(-1.5)
                    .foregroundStyle(OnboardingStyle.navy)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            Text(caption)
                .font(.footnote.weight(.bold))
                .foregroundStyle(OnboardingStyle.navy)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: OnboardingStyle.listCardRadius, style: .continuous).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: OnboardingStyle.listCardRadius, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(caption == StreakCopy.daysInARowLabel(number)
                                ? StreakCopy.daysInARow(number) : "\(number), \(caption)")
        .accessibilityIdentifier(identifier)
    }
}

/// The pill (screens 7 and 8). A tap on it opens Settings; left alone, it goes away by itself. Only the capsule takes
/// touches.
struct StreakPill: View {
    let text: String
    let onTap: () -> Void
    @ScaledMetric(relativeTo: .subheadline) private var iconSize: CGFloat = 13

    var body: some View {
        Button(action: onTap) { capsule }
            .buttonStyle(.plain)
            .accessibilityLabel(text)
            .accessibilityIdentifier("streak_pill")
    }

    private var capsule: some View {
        HStack(spacing: 6) {
            StreakBolt(size: iconSize, color: OnboardingStyle.navy)
            Text(text)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(OnboardingStyle.navy)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Capsule().fill(OnboardingStyle.skyLight))
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        .contentShape(Capsule())
    }
}

/// The full screen of a big day (screen 9) and of a missed day (screen 10).
struct StreakFullScreen: View {
    let message: StreakMessage
    let current: Int
    let best: Int
    let clearedBytes: Int64
    let onClose: () -> Void
    let onShare: () -> Void

    private var title: String {
        switch message {
        case .bigDay(let day): return StreakCopy.daysInARowBang(day)
        default: return StreakCopy.welcomeBack
        }
    }

    private var bestLine: String {
        if case .welcomeBack = message { return StreakCopy.bestStreakIs(best) }
        return current >= best ? StreakCopy.bestStreak : StreakCopy.bestStreakIs(best)
    }

    private var caption: String {
        if case .welcomeBack = message { return StreakCopy.newStreak }
        return StreakCopy.comeBack(day: current + 1)
    }

    private var isWelcomeBack: Bool { if case .welcomeBack = message { return true } else { return false } }

    var body: some View {
        ZStack {
            SkyBackground(step: 0, drifts: false)
            OnboardingScaffold(layout: .hero, solidButtonArea: true) {
                CloudMascot(width: 150, floats: true)
                    .padding(.bottom, 20)
                SkyTitle(text: title, size: .large, identifier: "streak_title")
                    .padding(.bottom, 12)
                VStack(spacing: 4) {
                    BalancedText(text: bestLine)
                    if clearedBytes > 0 { BalancedText(text: StreakCopy.clearedSoFar(Fmt.bytes(clearedBytes))) }
                }
                .font(.body.leading(.tight))
                .foregroundStyle(OnboardingStyle.body)
                .padding(.bottom, 20)
                StreakNumberCard(number: current, caption: caption)
            } buttons: {
                if !isWelcomeBack {
                    Button(StreakCopy.share, action: onShare)
                        .buttonStyle(SkySecondaryButtonStyle())
                        .accessibilityIdentifier("streak_share")
                }
                Button(isWelcomeBack ? StreakCopy.letsGo : StreakCopy.keepGoing, action: onClose)
                    .buttonStyle(SkyPrimaryButtonStyle())
                    .accessibilityIdentifier("streak_close")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(OnboardingStyle.sky.ignoresSafeArea())
        .environment(\.colorScheme, .light)
        // Dark status bar text on the sky, as the onboarding does (it turns white again when this screen goes).
        .preferredColorScheme(.light)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("streak_screen")
    }
}

// MARK: - The share picture

/// The picture the Share button sends (pictures 14 and 15): 1080 x 1080, sky, the cloud, one line, the site. It never
/// shows a photo.
struct ShareCardView: View {
    let title: String

    var body: some View {
        ZStack {
            LinearGradient(colors: [OnboardingStyle.sky, OnboardingStyle.skyLight], startPoint: .top, endPoint: .bottom)
            VStack(spacing: 0) {
                Image("OnboardingMascot")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 420)
                    .shadow(color: .black.opacity(0.12), radius: 24, y: 12)
                    .padding(.bottom, 48)
                Text(title)
                    .font(.system(size: ShareCardView.fontSize(for: title), weight: .black))
                    .tracking(-3)
                    .lineSpacing(-4)
                    .foregroundStyle(OnboardingStyle.navy)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 840)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 36)
                Text(verbatim: "cloudfull.app")
                    .font(.system(size: 50, weight: .semibold))
                    .foregroundStyle(OnboardingStyle.navy)
            }
        }
        .frame(width: 1080, height: 1080)
        .environment(\.colorScheme, .light)
    }
}

extension String {
    /// Every plain space becomes a no-break space, so a size such as "12 GB" never splits at a line end.
    var withNoBreakSpaces: String { replacingOccurrences(of: " ", with: "\u{00A0}") }
}

extension ShareCardView {
    static let textWidth: CGFloat = 840
    static let baseFontSize: CGFloat = 130

    /// Width of one line at a font size, with the same weight and tracking as the picture.
    static func lineWidth(_ line: String, fontSize: CGFloat) -> CGFloat {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: fontSize, weight: .black),
            .kern: -3,
        ]
        return ceil((line as NSString).size(withAttributes: attributes).width)
    }

    /// Every line gets 840 pt. A title with no break (Japanese, Chinese: no spaces to balance on) stays on ONE line and the
    /// font gets smaller instead, so it never wraps inside a word and never leaves one or two characters alone.
    static func maxWidth(lineCount: Int) -> CGFloat { textWidth }

    /// 130 pt, or smaller when a line of the (already balanced) title is wider than the text width.
    /// So no line wraps by itself and the title never takes a third line.
    static func fontSize(for title: String) -> CGFloat {
        var size = baseFontSize
        let lines = title.components(separatedBy: "\n")
        let limit = maxWidth(lineCount: lines.count)
        while size > 40, lines.contains(where: { lineWidth($0, fontSize: size) > limit }) { size -= 2 }
        return size
    }

    /// Two balanced lines, so no line holds one or two words alone ("7 days / in a row!", not "7 days in / a row!").
    /// A title with no spaces (or with a break already) stays as it is.
    static func balanced(_ title: String) -> String {
        let words = title.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard words.count >= 3, !title.contains("\n") else { return title }
        var best: (index: Int, gap: Int)?
        for index in 1..<words.count {
            let first = words[..<index].joined(separator: " ").count
            let second = words[index...].joined(separator: " ").count
            // A side with 1 or 2 characters would sit alone on its line ("连续 / 7 天！"): not a split.
            guard first > 2, second > 2 else { continue }
            let gap = abs(first - second)
            if best == nil || gap < best!.gap { best = (index, gap) }
        }
        guard let best else { return title }
        return words[..<best.index].joined(separator: " ") + "\n" + words[best.index...].joined(separator: " ")
    }
}

@MainActor
enum ShareImage {
    /// Draws the picture and writes it into its own folder in the temporary directory. Nil when it cannot.
    static func render(title: String) -> URL? {
        let renderer = ImageRenderer(content: ShareCardView(title: ShareCardView.balanced(title)))
        renderer.scale = 1
        renderer.proposedSize = ProposedViewSize(width: 1080, height: 1080)
        guard let image = renderer.uiImage, let data = image.pngData() else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let url = folder.appendingPathComponent("cloudfull.png")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url)
            return url
        } catch {
            return nil
        }
    }
}

// MARK: - The host

/// True while the streak full screen is up. The video feed pauses, as it does under the bin.
@MainActor
final class StreakCover: ObservableObject {
    static let shared = StreakCover()
    private let count: @MainActor (StreakMessage) -> Void
    private let countPillSeen: @MainActor () -> Void
    private let countPillTap: @MainActor () -> Void
    private let openSettings: @MainActor () -> Void

    init(count: @escaping @MainActor (StreakMessage) -> Void = StreakCover.liveCount,
         countPillSeen: @escaping @MainActor () -> Void = StreakCover.livePillSeen,
         countPillTap: @escaping @MainActor () -> Void = { Usage.shared.streakPillTapped() },
         openSettings: @escaping @MainActor () -> Void = { AppModeStore.shared.select(.settings) }) {
        self.count = count
        self.countPillSeen = countPillSeen
        self.countPillTap = countPillTap
        self.openSettings = openSettings
    }

    @MainActor static func livePillSeen() {
        StreakStore.shared.shown()
        Usage.shared.streakPillShown()
    }

    @MainActor static func liveCount(_ message: StreakMessage) {
        StreakStore.shared.shown()
        if case .bigDay(let day) = message { Usage.shared.streakBigDayShown(day) } else { Usage.shared.streakWelcomeBackShown() }
    }
    @Published private(set) var isUp = false
    /// The message of the full screen that is up, and the day it was shown on.
    @Published private(set) var message: StreakMessage?
    private(set) var messageDay: String?
    /// The pill is on screen. The bin tip waits for it.
    @Published private(set) var pillUp = false
    /// The message that is up was counted as shown (and used up).
    private(set) var counted = false

    func present(_ message: StreakMessage, day: String) {
        messageDay = day
        counted = false
        self.message = message
        if !isUp { isUp = true }
    }

    func dismiss() {
        messageDay = nil
        if message != nil { message = nil }
        if isUp { isUp = false }
    }

    /// Counts the message that is up as shown, once: after 0.5 s on screen, or when the person closes it earlier.
    func countShown(_ message: StreakMessage) {
        guard self.message == message, !counted else { return }
        counted = true
        count(message)
    }

    /// The person closes the screen (or shares). It counts as shown even inside the first 0.5 s, so it does not come back.
    func closeByPerson() {
        if let message { countShown(message) }
        dismiss()
    }

    /// The pill that is up was counted as shown (and used up).
    private var pillCounted = false

    func setPill(_ up: Bool) {
        if up, !pillUp { pillCounted = false }
        if pillUp != up { pillUp = up }
    }

    /// Counts the pill that is up as shown, once: after 0.5 s on screen, or when the person taps it earlier.
    func countPill() {
        guard pillUp, !pillCounted else { return }
        pillCounted = true
        countPillSeen()
    }

    /// A tap on the pill: the message is used up, the pill goes and Settings opens.
    func tapPill() {
        guard pillUp else { return }
        countPill()
        countPillTap()
        setPill(false)
        openSettings()
    }

    /// The full screen of an earlier day closes (a new day began under it). The new day's message follows the rules.
    func dismissIfNotOf(day: String) {
        if message != nil, messageDay != day { dismiss() }
    }
}

/// A message counts as shown (and is used up) only after it was on screen for 0.5 s with the app in front.
enum SeenRule {
    static let seconds: Double = 0.5
    static func counts(onScreenFor seconds: Double, appActive: Bool) -> Bool { appActive && seconds >= Self.seconds }
}

/// Shows the pill of the day when the app is clear, and starts the full screen (`StreakFullLayer` draws it). `RootView`
/// mounts it above both modes, inside the Limited-access inset, so the pill sits under that bar.
struct StreakHost: View {
    @ObservedObject private var streak = StreakStore.shared
    @ObservedObject private var cover = StreakCover.shared
    @State private var pill: String?
    /// Counts the pills, so the timer of an old pill never takes down a newer one.
    @State private var pillToken = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    /// The seconds a message must be on screen, with the app in front, before it counts as shown.
    static let seenSeconds = SeenRule.seconds

    var body: some View {
        ZStack {
            if let pill {
                VStack {
                    StreakPill(text: pill, onTap: tapPill)
                        .padding(.top, 30)
                        .padding(.horizontal, 24)
                    Spacer()
                }
                .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: pill)
        // A ticker runs only while a message waits. Everything else is an event, so nothing polls for ever.
        .task(id: streak.pending != nil) {
            guard streak.pending != nil else { return }
            while !Task.isCancelled {
                evaluate()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onChange(of: streak.pending) { _, _ in evaluate() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                evaluate()
            }
        }
        // What the reminder needs (can the person use the app?) changes with these. They tell us when. The end of the
        // onboarding or of a store read may send none of them: the 1 s tick of `RootView` catches those.
        .onReceive(Entitlements.shared.objectWillChange) { _ in later() }
        .onReceive(StartPathStore.shared.objectWillChange) { _ in later() }
        .onReceive(PhotoLibraryService.shared.objectWillChange) { _ in later() }
        // A new local day while the app is in front: the day counts, the full screen of the old day closes.
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in dayChanged() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification).receive(on: DispatchQueue.main)) { _ in dayChanged() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange).receive(on: DispatchQueue.main)) { _ in
            timeZoneChanged()
        }
        .onAppear { evaluate() }
    }

    private func tapPill() {
        pillToken += 1   // the timers of this pill do nothing more
        pill = nil
        cover.tapPill()
    }

    private func later() {
        DispatchQueue.main.async { evaluate() }
    }

    private func dayChanged() {
        guard ForegroundRule.mayRunNow else { return }   // in the background the next open counts the day
        StreakOpen.dayChangedWhileActive()
        closeStaleFull()
        evaluate()
    }

    private func timeZoneChanged() {
        if ForegroundRule.mayRunNow {
            StreakReminder.shared.timeZoneChanged()
            DailyReminder.shared.timeZoneChanged()
        }
        dayChanged()
    }

    /// The full screen of an earlier day closes. The message of the new day follows the normal rules.
    private func closeStaleFull() { cover.dismissIfNotOf(day: streak.todayKey) }

    private func evaluate() {
        // Timers do nothing when the app is not in front: no message is used up where nobody sees it, and the reminder
        // of tomorrow stays.
        guard ForegroundRule.mayRunNow else { return }
        closeStaleFull()
        guard let message = StreakEvaluation.step(appState: UIApplication.shared.applicationState, gate: MessageGate.live(),
                                                  streak: streak, reminder: StreakReminder.shared,
                                                  lastUsable: &StreakEvaluation.lastUsable),
              pill == nil, cover.message == nil else { return }
        switch message {
        case .pill(let day):
            let text = day <= 1 ? StreakCopy.startsToday : StreakCopy.daysInARowBang(day)
            pill = text
            pillToken += 1
            let token = pillToken
            cover.setPill(true)
            AccessibilityNotification.Announcement(text).post()
            // It counts only after 0.5 s on screen, with the app in front.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(Self.seenSeconds))
                guard token == pillToken, pill != nil, SeenRule.counts(onScreenFor: Self.seenSeconds, appActive: ForegroundRule.mayRunNow) else {
                    if token == pillToken { pill = nil; cover.setPill(false) }
                    return
                }
                cover.countPill()
                try? await Task.sleep(for: .seconds(max(StreakLaunch.pillSeconds - Self.seenSeconds, 0)))
                if token == pillToken { pill = nil; cover.setPill(false) }
            }
        case .bigDay, .welcomeBack:
            cover.present(message, day: streak.todayKey)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(Self.seenSeconds))
                guard cover.message == message, SeenRule.counts(onScreenFor: Self.seenSeconds, appActive: ForegroundRule.mayRunNow) else {
                    // Not seen: it takes its screen back and the message waits.
                    if cover.message == message { cover.dismiss() }
                    return
                }
                cover.countShown(message)
            }
        }
    }
}

/// The part of `evaluate()` that does not draw: nothing happens while the app is not in front, else the reminder learns
/// whether the person can use the app, a stale message is dropped, and the message of today comes back when the gate is clear.
@MainActor
enum StreakEvaluation {
    /// What the reminder last learned. One value for the host and for the tick of `RootView`.
    static var lastUsable: Bool?

    /// Tells the reminder only when the answer changed, so a call each second costs nothing and draws nothing.
    /// While the store read is open the last answer stays: a person who leaves in that time keeps the reminder.
    static func syncReminder(appState: UIApplication.State, gate: MessageGate, reminder: StreakReminder,
                             lastUsable: inout Bool?) {
        guard ForegroundRule.mayRun(appState), !gate.storeReadOpen else { return }
        let usable = gate.personCanUseApp
        guard lastUsable != usable else { return }
        lastUsable = usable
        reminder.setUsable(usable)
    }

    /// The 1 s tick while the scene is active. A removed reminder comes back when the price or the onboarding ends.
    static func tick() {
        guard ForegroundRule.mayRunNow else { return }
        syncReminder(appState: UIApplication.shared.applicationState, gate: MessageGate.liveUsability(),
                     reminder: StreakReminder.shared, lastUsable: &lastUsable)
    }

    static func step(appState: UIApplication.State, gate: MessageGate, streak: StreakStore, reminder: StreakReminder,
                     lastUsable: inout Bool?) -> StreakMessage? {
        guard ForegroundRule.mayRun(appState) else { return nil }
        syncReminder(appState: appState, gate: gate, reminder: reminder, lastUsable: &lastUsable)
        streak.dropIfStale()
        guard let message = streak.messageForToday, gate.isClear(forMessage: message) else { return nil }
        return message
    }
}

/// The full screen of the streak. `RootView` draws it above the Limited-access bar too.
struct StreakFullLayer: View {
    let trash: TrashService
    @ObservedObject private var streak = StreakStore.shared
    @ObservedObject private var cover = StreakCover.shared
    @StateObject private var share = ShareCoordinator(purgesShareDirectory: false)

    var body: some View {
        ZStack {
            if let message = cover.message {
                StreakFullScreen(message: message, current: streak.current, best: streak.best,
                                 clearedBytes: StreakLaunch.clearedBytes ?? trash.reclaimedBytes,
                                 onClose: { cover.closeByPerson() }, onShare: { shareFull(message) })
                    .transition(.opacity)
                ActivityViewControllerHost(coordinator: share)
                    .frame(width: 0, height: 0)
                    .accessibilityIdentifier("share_sheet_host")
            }
        }
        .animation(.easeInOut(duration: 0.25), value: cover.message)
    }

    private func shareFull(_ message: StreakMessage) {
        guard case .bigDay(let day) = message else { return }
        cover.countShown(message)
        Usage.shared.streakBigDayShare()
        guard let url = ShareImage.render(title: StreakCopy.daysInARowBang(day)) else { return }
        share.presentImage(at: url)
    }
}
