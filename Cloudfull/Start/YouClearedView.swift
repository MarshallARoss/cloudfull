//
//  YouClearedView.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI
import UIKit

/// What the screen after Empty Bin shows. Made when the bin was emptied.
struct ClearedContent: Equatable, Identifiable {
    /// For the full screen cover. All bytes ever freed grow with each empty that shows a screen.
    var id: Int64 { total }
    /// C: the bytes freed just now.
    let bytes: Int64
    let isEstimated: Bool
    /// T: all the bytes Empty Bin ever freed (includes `bytes`).
    let total: Int64
    var screen: NextPlanScreen
    /// False for path B's first empty: no Share there.
    let showsShare: Bool
    /// The plan that screen 6 shows. It is used up (saved by name) only when the screen is on screen.
    var reachedTier: ICloudTier? = nil
    /// `cleared.gbToGo`, a band only, counted when the screen is on screen.
    var toGoBand: String? = nil
    var planBar: PlanBar = .known

    /// Whether the size of the library was there when the screen was made.
    enum PlanBar: Equatable {
        case known
        /// Still on its way: the screen shows with an empty bar.
        case waiting
        /// It came (or did not come) while the screen was up. The screen keeps the layout it started with.
        case late
    }

    /// The screen that is up takes the late answer. "You did it!" does not replace a screen that somebody reads: its bar
    /// is full, the plan is not used up, and the next Empty Bin shows it.
    func filled(with answer: ClearedContent) -> ClearedContent {
        var content = self
        content.planBar = .late
        if case .reached(let tier, _) = answer.screen {
            content.screen = .plan(tier: tier, toGoBytes: 0, fraction: 1)
            return content
        }
        content.screen = answer.screen
        content.toGoBand = answer.toGoBand
        return content
    }
}

/// What counts when the screen after Empty Bin is really on screen. A screen that was never made (the sheet closed
/// first) passes nil and counts nothing.
enum ClearedCounting {
    @MainActor
    static func shown(_ content: ClearedContent?, nextPlan: NextPlanStore, usage: Usage) {
        guard let content else { return }
        if let tier = content.reachedTier {
            nextPlan.markReached(tier)
            usage.nextPlanReached(tier.analyticsName)
        }
        if let band = content.toGoBand { usage.clearedGBToGo(band: band) }
        usage.clearedShown(kind: content.screen.kind)
    }
}

/// Counts one screen after Empty Bin one time: when it is on screen and its bar is settled, or when it closes first.
@MainActor
final class ClearedCounter {
    private var isUp = false
    private var isCounted = false

    /// A new screen is made.
    func start() {
        isUp = false
        isCounted = false
    }

    func shown(_ content: ClearedContent?, nextPlan: NextPlanStore, usage: Usage) {
        isUp = true
        changed(content, nextPlan: nextPlan, usage: usage)
    }

    func changed(_ content: ClearedContent?, nextPlan: NextPlanStore, usage: Usage) {
        guard content?.planBar != .waiting else { return }
        count(content, nextPlan: nextPlan, usage: usage)
    }

    func closes(_ content: ClearedContent?, nextPlan: NextPlanStore, usage: Usage) {
        count(content, nextPlan: nextPlan, usage: usage)
    }

    private func count(_ content: ClearedContent?, nextPlan: NextPlanStore, usage: Usage) {
        guard isUp, !isCounted, content != nil else { return }
        isCounted = true
        ClearedCounting.shown(content, nextPlan: nextPlan, usage: usage)
    }
}

/// The words of the screens after Empty Bin. The English text is the catalog key.
enum ClearedCopy {
    static func nextStopPlan(_ size: String) -> String { String(localized: "Next stop: the \(size) plan", comment: "Bar title: the next iCloud plan to go down to. The size is for example '50 GB'.") }
    static func nextStopCleared(_ size: String) -> String { String(localized: "Next stop: \(size) cleared", comment: "Bar title: a goal of space cleared. The size is for example '25 GB'.") }
    static func cleared(_ size: String) -> String { String(localized: "\(size) cleared", comment: "Bar label: the space cleared so far, for example '12 GB cleared'.") }
    static func soFar(_ size: String) -> String { String(localized: "\(size) so far", comment: "Bar label: all the space cleared since the start, for example '40 GB so far'.") }
    static func plan(_ size: String) -> String { String(localized: "\(size) plan", comment: "Bar label at the end: an iCloud plan, for example '50 GB plan'.") }
    static func aboutToGo(_ size: String) -> String { String(localized: "About \(size) to go", comment: "Bar label: the space left to the next plan, for example 'About 28 GB to go'.") }
    static func sinceStart(_ size: String) -> String { String(localized: "That is \(size) since you started.", comment: "Under the title: all the space cleared, for example 'That is 6 GB since you started.'") }
    static var estimatedNote: String { String(localized: "Estimated from your photos and videos. Your iPhone frees the space when it empties Recently Deleted.") }
    static var frees: String { String(localized: "Your iPhone frees the space when it empties Recently Deleted.") }
    static var youDidIt: String { String(localized: "You did it!") }
    /// The sentence of screen 6. The plan phrase (with its size) is a markdown link in every language, so the whole
    /// phrase is the underlined tap link. Keep `[...](cloudfull://plan)` as it is.
    static func fits(_ size: String) -> AttributedString {
        var text = AttributedString(localized: "Your photos and videos now fit the [\(size) iCloud plan](cloudfull://plan).",
                                    comment: "Screen 6. The size is for example '50 GB'. The words in [square brackets] are a link to the iCloud plan in Settings: put the brackets around the whole plan phrase with its size (not the verb or a particle). Keep (cloudfull://plan) exactly.")
        for run in text.runs where run.link != nil { text[run.range].underlineStyle = .single }
        return text
    }
    static var canSaveAbout: String { String(localized: "You can save about") }
    static func perYear(_ money: String) -> String { String(localized: "\(money) a year", comment: "A yearly amount of money, for example '$24 a year'.") }
    static var checkStorage: String { String(localized: "Check your storage in Settings first. Backups and other files use iCloud too.") }
    static var showMeHow: String { String(localized: "Show me how") }
    static var stepsTitle: String { String(localized: "Change your iCloud plan") }
    static var step1: String { String(localized: "Open Settings and tap your name.") }
    static var step2: String { String(localized: "Tap Subscriptions, then iCloud+.") }
    static var step3: String { String(localized: "Tap See All Plans and pick a smaller plan.") }
    static var openSettings: String { String(localized: "Open Settings") }
    static var done: String { String(localized: "Done") }
}

/// Opens the person's iCloud plan: the direct page, else the subscriptions page, else the steps.
@MainActor
enum PlanLink {
    static let direct = URL(string: "App-prefs:root=CASTLE&path=STORAGE_AND_BACKUP")
    static let subscriptions = URL(string: "https://apps.apple.com/account/subscriptions")

    /// `showSteps` runs when neither link opened.
    static func open(showSteps: @escaping () -> Void) {
        func tryURL(_ url: URL?, name: String, next: @escaping () -> Void) {
            guard let url else { next(); return }
            UIApplication.shared.open(url, options: [:]) { ok in
                Task { @MainActor in
                    if ok { Usage.shared.nextPlanLink(name) } else { next() }
                }
            }
        }
        tryURL(direct, name: "direct") {
            tryURL(subscriptions, name: "subscriptions") {
                Usage.shared.nextPlanLink("steps")
                showSteps()
            }
        }
    }
}

/// The screen after Empty Bin, in the look of the onboarding: what the person cleared, the next stop, and the streak.
/// It was the path B "You cleared" screen. Now it shows after every Empty Bin that freed space.
struct YouClearedView: View {
    let content: ClearedContent
    /// Keep going (or Continue). The caller closes the screen.
    let onKeepGoing: () -> Void
    /// The screen is on screen (once). The caller counts it then, not before.
    var onShown: () -> Void = {}

    @ObservedObject private var streak = StreakStore.shared
    @State private var saving: String?
    @State private var showsSteps = false
    @StateObject private var share = ShareCoordinator(purgesShareDirectory: false)
    @Environment(\.onboardingCompact) private var compact

    private var title: String {
        if case .reached = content.screen { return ClearedCopy.youDidIt }
        guard content.bytes > 0 else { return String(localized: "Your bin is empty!") }
        let size = Fmt.bytes(content.bytes)
        let line = content.isEstimated
            ? String(localized: "You cleared about \(size)!")
            : String(localized: "You cleared \(size)!")
        // The size starts the second line ("You cleared / 12 GB!"), as in the mock-up.
        return line.replacingOccurrences(of: " \(size)", with: "\n\(size)")
    }

    private var isReached: Bool { if case .reached = content.screen { return true } else { return false } }

    var body: some View {
        ZStack {
            SkyBackground(step: 0, drifts: false)

            if showsSteps {
                ChangePlanSteps(onDone: { showsSteps = false })
                    .transition(.opacity)
            } else {
                OnboardingScaffold(layout: layout, solidButtonArea: true) {
                    CloudMascot(width: cloudWidth, floats: true)
                        .padding(.bottom, 20)
                    SkyTitle(text: title, size: .large, identifier: "start_cleared_title")
                        .padding(.bottom, 12)
                    middle
                } buttons: {
                    buttons
                }
                .transition(.opacity)
            }
            ActivityViewControllerHost(coordinator: share)
                .frame(width: 0, height: 0)
                .accessibilityIdentifier("share_sheet_host")
        }
        .animation(.easeInOut(duration: 0.2), value: showsSteps)
        .animation(.easeInOut(duration: 0.3), value: content.planBar)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(OnboardingStyle.sky.ignoresSafeArea())
        .environment(\.colorScheme, .light)
        // Dark status bar text on the sky, as the onboarding does (it turns white again when this screen goes).
        .preferredColorScheme(.light)
        // Without `.contain`, the identifier would replace the button's own.
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("start_cleared")
        .task(id: content) { await loadSaving() }
        .onAppear { onShown() }
        .onChange(of: content.planBar) {
            // The plan came while the screen was up: VoiceOver says it.
            if let bar { AccessibilityNotification.Announcement("\(bar.title). \(bar.right)").post() }
        }
    }

    private var layout: OnboardingLayout {
        guard content.planBar == .known else { return .top }
        switch content.screen {
        case .plan, .near: return .top
        case .total, .reached: return .hero
        }
    }

    private var cloudWidth: CGFloat {
        guard content.planBar == .known else { return compact ? 90 : 118 }
        switch content.screen {
        case .plan, .near: return compact ? 90 : 118
        case .total, .reached: return compact ? 120 : 150
        }
    }

    // MARK: The middle of each screen

    /// What the bar card says: a plan, a near goal, or an empty bar that waits for its plan. Nil: no bar.
    private struct Bar {
        let title: String
        let fraction: Double
        let right: String
        var isWaiting = false
    }

    private var bar: Bar? {
        switch content.screen {
        case .plan(let tier, let toGo, let fraction):
            // A full bar with no "to go": the plan was reached, and "You did it!" has no place on this screen.
            return Bar(title: ClearedCopy.nextStopPlan(tier.displaySize), fraction: fraction,
                       right: toGo == 0 ? ClearedCopy.plan(tier.displaySize) : ClearedCopy.aboutToGo(SavingsCopy.gb(SavingsMath.deleteGB(excess: toGo))))
        case .near(let goal, _, let fraction):
            return Bar(title: ClearedCopy.nextStopCleared(SavingsCopy.gb(goal)), fraction: fraction, right: SavingsCopy.gb(goal))
        case .total where content.planBar == .waiting:
            return Bar(title: ClearedCopy.nextStopPlan(ICloudTier.gb200.displaySize), fraction: 0, right: "", isWaiting: true)
        case .total, .reached:
            return nil
        }
    }

    @ViewBuilder private var middle: some View {
        switch content.screen {
        case .plan, .near, .total:
            // One card for all: a bar that waits fills up when its plan comes, and nothing else moves.
            if let bar {
                ClearedBarCard(title: bar.title, fraction: bar.fraction, left: leftLabel, right: bar.right, isWaiting: bar.isWaiting)
                    .padding(.top, 8)
                    .transition(.opacity)
            } else if content.total > content.bytes, Fmt.bytes(content.total) != Fmt.bytes(content.bytes) {
                BalancedText(text: ClearedCopy.sinceStart(Fmt.bytes(content.total))).font(.body.leading(.tight)).foregroundStyle(OnboardingStyle.body)
                    .padding(.bottom, 4)
            }
            streakCard.padding(.top, 12)
            note(bar == nil ? ClearedCopy.frees : ClearedCopy.estimatedNote)
        case .reached(let tier, _):
            fitsText(tier)
                .padding(.bottom, 16)
            if let saving {
                VStack(spacing: 2) {
                    Text(ClearedCopy.canSaveAbout)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(OnboardingStyle.body)
                    Text(ClearedCopy.perYear(saving))
                        .font(.system(size: 38, weight: .black))
                        .tracking(-1)
                        .foregroundStyle(OnboardingStyle.navy)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }
                .padding(.vertical, 14)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: OnboardingStyle.listCardRadius, style: .continuous).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: OnboardingStyle.listCardRadius, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("cleared_saving")
            }
            note(ClearedCopy.checkStorage).padding(.top, 12)
        }
    }

    /// "50 GB so far" when the total is more than this empty, else "12 GB cleared".
    private var leftLabel: String {
        Fmt.bytes(content.total) == Fmt.bytes(content.bytes)
            ? ClearedCopy.cleared(Fmt.bytes(content.total))
            : ClearedCopy.soFar(Fmt.bytes(content.total))
    }

    @ViewBuilder private var streakCard: some View {
        // The streak is read live, so a day that changes under this screen shows the new number.
        if streak.current > 0 {
            StreakNumberCard(number: streak.current, caption: StreakCopy.daysInARowLabel(streak.current), identifier: "cleared_streak")
        }
    }

    private func note(_ text: String) -> some View {
        BalancedText(text: text)
            .font(.footnote)
            .foregroundStyle(OnboardingStyle.body)
            .padding(.top, 14)
    }

    /// The sentence of screen 6, with the plan name as an underlined link.
    private func fitsText(_ tier: ICloudTier) -> some View {
        let size = tier.displaySize
        return BalancedText(attributed: ClearedCopy.fits(size))
            .font(.body.leading(.tight))
            .foregroundStyle(OnboardingStyle.body)
            .tint(OnboardingStyle.body)
            .environment(\.openURL, OpenURLAction { _ in
                Usage.shared.nextPlanPlanLink()
                PlanLink.open { showsSteps = true }
                return .handled
            })
            .accessibilityIdentifier("cleared_plan_link")
    }

    // MARK: Buttons

    @ViewBuilder private var buttons: some View {
        if isReached {
            Button(StreakCopy.keepGoing) { keepGoing() }
                .buttonStyle(SkySecondaryButtonStyle())
                .accessibilityIdentifier("start_cleared_continue")
            Button(ClearedCopy.showMeHow) {
                Usage.shared.nextPlanShowMeHow()
                showsSteps = true
            }
            .buttonStyle(SkyPrimaryButtonStyle())
            .accessibilityIdentifier("cleared_show_me_how")
        } else {
            if content.showsShare {
                Button(StreakCopy.share) { shareTapped() }
                    .buttonStyle(SkySecondaryButtonStyle())
                    .accessibilityIdentifier("cleared_share")
            }
            Button(StreakCopy.keepGoing) { keepGoing() }
                .buttonStyle(SkyPrimaryButtonStyle())
                .accessibilityIdentifier("start_cleared_continue")
        }
    }

    private func keepGoing() {
        Usage.shared.clearedClosed()
        onKeepGoing()
    }

    private func shareTapped() {
        Usage.shared.clearedShare()
        guard let url = ShareImage.render(title: StreakCopy.iCleared(Fmt.bytes(content.bytes))) else { return }
        share.presentImage(at: url)
    }

    private func loadSaving() async {
        guard case .reached(let tier, let before) = content.screen else { saving = nil; return }
        saving = await NextPlanStore.shared.savingText(tier: tier, fitsBefore: before)
    }
}

/// The white card with the bar (screens 3 and 4).
private struct ClearedBarCard: View {
    let title: String
    let fraction: Double
    let left: String
    let right: String
    /// The plan is not known yet: the title is a gray line (its text only gives the line its length).
    var isWaiting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.footnote.weight(.bold))
                .foregroundStyle(OnboardingStyle.navy)
                .redacted(reason: isWaiting ? .placeholder : [])
                .fixedSize(horizontal: false, vertical: true)
            ClearedBar(fraction: fraction, track: Color.black.opacity(0.1), fill: OnboardingStyle.sky)
                .frame(height: 8)
            HStack(alignment: .firstTextBaseline) {
                Text(left)
                Spacer(minLength: 8)
                Text(right).multilineTextAlignment(.trailing)
            }
            .font(.caption2.weight(.bold))
            .foregroundStyle(OnboardingStyle.navy)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: OnboardingStyle.listCardRadius, style: .continuous).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: OnboardingStyle.listCardRadius, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isWaiting ? left : "\(title). \(left). \(right)")
        .accessibilityIdentifier(isWaiting ? "cleared_bar_waiting" : "cleared_bar")
    }
}

/// A thin bar. `fraction` is 0 to 1.
struct ClearedBar: View {
    let fraction: Double
    let track: Color
    let fill: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(fill)
                    .frame(width: max(proxy.size.height, proxy.size.width * CGFloat(min(max(fraction, 0), 1))))
            }
        }
        .accessibilityHidden(true)
    }
}

/// The steps page: how to change the iCloud plan, in Settings.
private struct ChangePlanSteps: View {
    let onDone: () -> Void
    private let steps = [ClearedCopy.step1, ClearedCopy.step2, ClearedCopy.step3]

    var body: some View {
        OnboardingScaffold(layout: .top, solidButtonArea: true) {
            CloudMascot(width: 100)
                .padding(.bottom, 16)
            SkyTitle(text: ClearedCopy.stepsTitle, size: .medium, identifier: "cleared_steps_title")
                .padding(.bottom, 18)
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(index + 1)")
                            .font(.headline.weight(.black))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(OnboardingStyle.navy))
                            .accessibilityHidden(true)
                        BalancedText(text: step, alignment: .leading)
                            .font(.body)
                            .foregroundStyle(OnboardingStyle.navy)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: OnboardingStyle.listCardRadius, style: .continuous).fill(Color.white))
            BalancedText(text: ClearedCopy.checkStorage)
                .font(.footnote)
                .foregroundStyle(OnboardingStyle.body)
                .padding(.top, 14)
        } buttons: {
            Button(ClearedCopy.done, action: onDone)
                .buttonStyle(SkySecondaryButtonStyle())
                .accessibilityIdentifier("cleared_steps_done")
            Button(ClearedCopy.openSettings) {
                // The same order of links as the plan link; the steps are on screen already.
                PlanLink.open { }
            }
            .buttonStyle(SkyPrimaryButtonStyle())
            .accessibilityIdentifier("cleared_steps_open")
        }
    }
}
