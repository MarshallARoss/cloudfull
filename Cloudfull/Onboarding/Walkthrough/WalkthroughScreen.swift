//
//  WalkthroughScreen.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI
import UIKit

// MARK: - Layout (pure)

/// Sizes and positions of the walk-through, in the mock-up's points
/// (402 x 874) and in card design units (306 x 513, MOTION section 4.0).
enum WalkthroughLayout {
    static let cardSize = CGSize(width: 306, height: 513)
    static let cardRadius: CGFloat = 28

    // The column above and below the card.
    static let mascotWidth: CGFloat = 84
    /// The mascot image is 1603 x 1039.
    static let mascotHeight: CGFloat = mascotWidth * 1039 / 1603
    static let mascotTop: CGFloat = 21
    static let pillTop: CGFloat = 16
    static let pillHeight: CGFloat = 44
    static let cardTop: CGFloat = 12
    /// The least space kept between the card and `Continue`.
    static let cardBottomGap: CGFloat = 16
    /// The row above `Continue` that holds the "Share with a friend" link
    /// (empty until the end, so the card never moves). Layout height 32 pt;
    /// the button inside keeps a 44 pt tap area that overhangs the row by 6 pt
    /// above and below (into the gap above the card's bottom margin and above
    /// Continue), so the card keeps full size on the 402 x 874 mock-up phone.
    static let shareLinkRowHeight: CGFloat = 32

    /// Space under the region top that is not the card: the gap above it and
    /// the gap below it.
    static let regionChrome: CGFloat = cardTop + cardBottomGap

    // Rail inside the card.
    static let railCentre = CGPoint(x: 270, y: 309)
    static let railItemWidth: CGFloat = 52
    /// `Rail.itemHeight` (40 + 3 + 13), so the item centres are 56 apart.
    static let railItemHeight: CGFloat = Rail.itemHeight

    /// The rail item centres from top (Keep) to bottom (Delete).
    static var railCentresY: [CGFloat] {
        (0..<5).map { railCentre.y + CGFloat($0 - 2) * railItemHeight }
    }

    /// Ring centres in card design units (MOTION 4.0, 3b). The live rings sit
    /// on the real controls' bounds; these are the fallback and the test truth.
    static let ringCentres: [WalkTarget: CGPoint] = [
        .delete: CGPoint(x: 270, y: 421),
        .shrink: CGPoint(x: 270, y: 365),
        .share: CGPoint(x: 270, y: 253),
        .keep: CGPoint(x: 270, y: 197),
        .bin: CGPoint(x: 276, y: 38),
        .mode: CGPoint(x: 278, y: 477),
        .photosSettings: CGPoint(x: 238, y: 473),
        .emptyBin: CGPoint(x: 153, y: 468),
    ]

    static func ringSize(for target: WalkTarget) -> CGSize {
        switch target {
        case .emptyBin: CGSize(width: 284, height: 64)
        case .photosSettings: CGSize(width: 120, height: 60)
        default: CGSize(width: 52, height: 52)
        }
    }

    /// How long a page may show only its grey fill before the wait spinner shows.
    static let waitSpinnerDelay: Duration = .milliseconds(500)

    /// True when a page shows the system spinner on its fill: no poster and
    /// no video frame yet, and the delay passed (no flash on a fast phone).
    /// A slot that settled with nothing (dead pick, or fewer than 3 ids)
    /// never shows it: nothing is coming.
    static func showsWaitSpinner(hasPoster: Bool, isReady: Bool, delayElapsed: Bool,
                                 isSettledEmpty: Bool = false) -> Bool {
        !hasPoster && !isReady && delayElapsed && !isSettledEmpty
    }

    /// The halo band outside every ring border.
    static let halo: CGFloat = 8

    /// The card's scale: 1 when it fits, smaller on a short phone. Never
    /// larger than the design, never below 0.3 (huge text on a tiny screen).
    static func cardScale(available: CGFloat, width: CGFloat = .infinity) -> CGFloat {
        max(0.3, min(1, available / cardSize.height, width / cardSize.width))
    }

    /// The card's scale from the measured region under the pill (card, dots
    /// and gaps). The view calls exactly this. Before the first measure
    /// (zero size) the card draws at full size.
    static func cardScale(regionHeight: CGFloat, regionWidth: CGFloat) -> CGFloat {
        guard regionHeight > 0, regionWidth > 0 else { return 1 }
        return cardScale(available: regionHeight - regionChrome, width: regionWidth - 32)
    }

    /// The region height the view's column leaves on a screen at the
    /// default text size: the input the tests give `cardScale(regionHeight:regionWidth:)`.
    static func regionHeight(screenHeight: CGFloat, safeTop: CGFloat, safeBottom: CGFloat) -> CGFloat {
        let continueInset = OnboardingStyle.buttonHeight + 16 + shareLinkRowHeight
        let content = screenHeight - safeTop - safeBottom - continueInset
        return content - mascotTop - mascotHeight - pillTop - pillHeight
    }

    // MARK: Pill text-size limit

    /// The text sizes the pill may use, smallest first. Never above
    /// xxxLarge; on a narrow column, lower (see `pillTypeLimit`).
    static let pillTypeSizes: [DynamicTypeSize] = [.xSmall, .small, .medium, .large, .xLarge, .xxLarge, .xxxLarge]
    static let pillSteps: [WalkthroughStep] = [.delete, .shrink, .emptyBin, .photosSettings, .keep, .share]
    /// `featurePillChrome` puts 18 pt on each side.
    static let pillChromeInset: CGFloat = 36
    static let pillIconBase: CGFloat = 20
    static let pillGap: CGFloat = 8

    /// The width of one pill (chrome included) at a text size, from the same
    /// fonts and symbols the pill draws: `.headline` words, icons of a
    /// headline-scaled 20 pt, the Keep cloud 1.2 times that, 8 pt gaps.
    static func pillWidth(_ step: WalkthroughStep, size: DynamicTypeSize) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
        let font = UIFont.preferredFont(forTextStyle: .headline, compatibleWith: traits)
        let words = (step.pillWords as NSString).size(withAttributes: [.font: font]).width
        let icon = UIFontMetrics(forTextStyle: .headline).scaledValue(for: pillIconBase, compatibleWith: traits)
        var icons: [CGFloat] = []
        if step.usesCloudIcon {
            icons = [icon * 1.2]
        } else {
            let config = UIImage.SymbolConfiguration(pointSize: icon)
            icons = step.pillIcons.map { UIImage(systemName: $0, withConfiguration: config)?.size.width ?? icon }
        }
        let gaps = CGFloat(icons.count) * pillGap
        return ceil(words) + icons.reduce(0, +) + gaps + pillChromeInset
    }

    /// The largest text size (at most xxxLarge) at which every pill fits on
    /// one line in `columnWidth`, unscaled and untruncated. On a very narrow
    /// column (320 pt Display Zoom) this can be below the person's size;
    /// the smallest size is the floor, and the words' minimum scale factor
    /// stays as the last guard.
    static func pillTypeLimit(columnWidth: CGFloat) -> DynamicTypeSize {
        guard columnWidth > 0 else { return .xxxLarge }
        var best: DynamicTypeSize = pillTypeSizes[0]
        for size in pillTypeSizes {
            let widest = pillSteps.map { pillWidth($0, size: size) }.max() ?? 0
            if widest <= columnWidth { best = size } else { break }
        }
        return best
    }
}

/// DEBUG launch argument for still screenshots.
enum WalkthroughLaunch {
    #if DEBUG
    /// `-cloudfull-walkthrough-at=<seconds>`: show the walk-through frozen at
    /// that script time, with no clock and no animation.
    static let atArgument = "-cloudfull-walkthrough-at="
    #endif

    static var frozenTime: Double? {
        #if DEBUG
        for argument in ProcessInfo.processInfo.arguments where argument.hasPrefix(atArgument) {
            return Double(argument.dropFirst(atArgument.count))
        }
        #endif
        return nil
    }
}

// MARK: - Screen

/// Onboarding step 5: a watch-only demo with the person's own videos. It
/// plays once (about 24 s). A light `Skip` shows from the start; at the end
/// `Continue` and a "Share with a friend" link show. The link opens the
/// app's real share sheet for video 3; nothing opens it by itself. It does
/// not loop. The sky is drawn by the flow, not here.
struct WalkthroughScreen: View {
    let isBusy: Bool
    /// The slide into this screen has not finished: Skip waits (the flow
    /// drops a skip during the slide, as it drops a tap).
    var isTransitioning = false
    let onButton: (OnboardingButton) -> Void
    let onEvent: (WalkthroughReport) -> Void
    #if DEBUG
    /// A fixed script time for previews; the DEBUG launch argument does the
    /// same in the app. Neither exists in Release.
    let previewTime: Double?

    init(isBusy: Bool,
         isTransitioning: Bool = false,
         onButton: @escaping (OnboardingButton) -> Void,
         onEvent: @escaping (WalkthroughReport) -> Void,
         previewTime: Double? = nil) {
        self.isBusy = isBusy
        self.isTransitioning = isTransitioning
        self.onButton = onButton
        self.onEvent = onEvent
        self.previewTime = previewTime
    }
    #else
    init(isBusy: Bool,
         isTransitioning: Bool = false,
         onButton: @escaping (OnboardingButton) -> Void,
         onEvent: @escaping (WalkthroughReport) -> Void) {
        self.isBusy = isBusy
        self.isTransitioning = isTransitioning
        self.onButton = onButton
        self.onEvent = onEvent
    }
    #endif

    @StateObject private var media = WalkthroughMedia()
    @State private var state = WalkState()
    /// Changing it cancels the clock task and starts a new one.
    @State private var runID = 0
    /// Changing it rebuilds the card, so no token reset can fire an animator.
    @State private var epoch = 0
    @State private var paused = false
    @State private var leftApp = false
    @State private var regionHeight: CGFloat = 0
    @State private var regionWidth: CGFloat = 0
    @State private var loadTask: Task<Void, Never>?
    @State private var reportedMissing: Set<Int> = []
    @State private var loadToken = 0
    @State private var reloadOnRun = false
    /// The app left after the end: on return, keep the end and play on.
    @State private var resumeAfterEnd = false
    /// The pending release of the page that scrolled away.
    @State private var releaseTask: Task<Void, Never>?
    /// The share path of the app, used when the person taps "Share with a friend".
    @StateObject private var shareCoordinator = ShareCoordinator()
    /// When the first frame played (the clock of the Skip seconds). Nil
    /// until then.
    @State private var firstFrameAt: ContinuousClock.Instant?

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @AccessibilityFocusState private var continueFocused: Bool

    private var frozenTime: Double? {
        #if DEBUG
        return previewTime ?? WalkthroughLaunch.frozenTime
        #else
        return nil
        #endif
    }

    private var scale: CGFloat {
        WalkthroughLayout.cardScale(regionHeight: regionHeight, regionWidth: regionWidth)
    }

    /// The pill's text-size cap for the column it sits in. Applied where the
    /// pill is created, so its scaled icons obey it too.
    private var pillLimit: DynamicTypeSize {
        WalkthroughLayout.pillTypeLimit(columnWidth: regionWidth - 2 * OnboardingStyle.columnInset)
    }

    var body: some View {
        VStack(spacing: 0) {
            CloudMascot(width: WalkthroughLayout.mascotWidth, floats: false)
                .padding(.top, WalkthroughLayout.mascotTop)
            WalkthroughPill(step: state.pill)
                .dynamicTypeSize(...pillLimit)
                .padding(.top, WalkthroughLayout.pillTop)
                .padding(.horizontal, OnboardingStyle.columnInset)
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onGeometryChange(for: CGSize.self) { $0.size } action: {
                    regionHeight = $0.height
                    regionWidth = $0.width
                }
                .overlay(alignment: .top) { stage }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { continueArea }
        .background {
            // Zero-size: presents the system share sheet from the coordinator.
            ActivityViewControllerHost(coordinator: shareCoordinator)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
        .task(id: runID) { await run() }
        .onChange(of: scenePhase) { _, phase in handle(phase) }
        .onChange(of: voiceOver) { _, on in
            if on, frozenTime == nil { onEvent(.continueAvailable) }
        }
        .onDisappear {
            media.pauseAll()
            stopLoading()
            // Stop the media object's own requests too (only here: a
            // Continue tap the flow drops must not stop a running demo).
            media.cancelAndRelease()
            releaseTask?.cancel()
            releaseTask = nil
            shareCoordinator.cancelShare()
        }
    }

    // MARK: Stage

    private var stage: some View {
        let s = scale
        return VStack(spacing: 0) {
            WalkthroughCard(state: state, media: media, frozenTime: frozenTime,
                            shareDownload: shareCoordinator.download?.fraction,
                            callout: shareCoordinator.calloutMessage)
                .id(epoch)
                .scaleEffect(s, anchor: .top)
                .frame(width: WalkthroughLayout.cardSize.width * s,
                       height: WalkthroughLayout.cardSize.height * s,
                       alignment: .top)
        }
        .padding(.top, WalkthroughLayout.cardTop)
        .contentShape(Rectangle())
        .onTapGesture {
            // Watch-only: a tap does nothing but is counted (K2).
            if !state.continueShown { onEvent(.tapDuringPlay(state.pill)) }
        }
    }

    // MARK: Continue

    /// Always the height of the link row plus the button, so nothing moves
    /// when they appear. Before the end the button's slot holds a light
    /// `Skip`; at the end it holds `Continue`, and the row above it holds
    /// the "Share with a friend" link.
    private var continueArea: some View {
        VStack(spacing: 0) {
            shareLinkRow
            ZStack {
                Text("Continue")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: OnboardingStyle.buttonHeight)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .hidden()
                    .accessibilityHidden(true)
                // VoiceOver: Continue from the start; the demo still plays.
                if state.continueShown || voiceOver {
                    Button("Continue") { onButton(.continue) }
                        .buttonStyle(SkyPrimaryButtonStyle())
                        .disabled(isBusy)
                        .accessibilityIdentifier("onboarding_walkthrough_continue")
                        .accessibilityFocused($continueFocused)
                        .onAppear { focusContinueIfEnded() }
                        .onChange(of: state.continueShown) { _, shown in
                            if shown { focusContinueIfEnded() }
                        }
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 16)))
                } else {
                    // From the first frame to the end. VoiceOver has Continue instead.
                    Button { skip() } label: {
                        Text("Skip")
                            .font(.body)
                            .foregroundStyle(OnboardingStyle.navy.opacity(0.6))
                            .frame(minWidth: 88, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isBusy || isTransitioning)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .accessibilityIdentifier("onboarding_walkthrough_skip")
                    .transition(.opacity)
                }
            }
        }
        .padding(.horizontal, OnboardingStyle.columnInset)
        .frame(maxWidth: OnboardingStyle.maxColumnWidth)
        .frame(maxWidth: .infinity)
        .padding(.bottom, 16)
    }

    /// The light "Share with a friend" link above Continue. It shows only
    /// after the end and never opens the sheet by itself.
    private var shareLinkRow: some View {
        ZStack {
            // Needs video 3: with fewer than 3 videos there is nothing to share.
            if state.continueShown, media.ids.count >= 3 {
                Button { tapShareLink() } label: {
                    Label("Share with a friend", systemImage: "square.and.arrow.up")
                        .font(.body)
                        .foregroundStyle(OnboardingStyle.navy.opacity(0.6))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, -6)   // 44 pt tap area inside a 32 pt row
                .disabled(isBusy)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .accessibilityIdentifier("onboarding_walkthrough_share_link")
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, minHeight: WalkthroughLayout.shareLinkRowHeight)
    }

    /// Skip: stops the demo (clock, players, a running share) and leaves like
    /// Continue. It never counts as the end.
    private func skip() {
        // The button is disabled while busy or sliding, and the flow drops a skip then too:
        // the demo is stopped only here, once the tap can be accepted.
        guard frozenTime == nil, !state.continueShown, !isBusy, !isTransitioning else { return }
        let seconds = firstFrameAt.map { Int((ContinuousClock.now - $0).components.seconds) }
        paused = true
        runID += 1
        releaseTask?.cancel()
        releaseTask = nil
        stopLoading()
        media.pauseAll()
        shareCoordinator.cancelShare()
        onEvent(.skipped(secondsFromFirstFrame: seconds))
    }

    /// Opens the app's real share sheet for video 3.
    private func tapShareLink() {
        guard state.continueShown, media.ids.indices.contains(2) else { return }
        let run = runID
        let handlers = ShareCoordinator.WalkthroughShareHandlers(
            opened: {
                // Called when UIKit has really presented the sheet.
                guard run == runID else { return }
                onEvent(.shareOpened)
            },
            finished: { target in
                guard run == runID else { return }
                if let target { onEvent(.shareFinished(target)) }
            })
        // Counted only when the share really starts.
        if shareCoordinator.beginWalkthroughShare(assetID: media.ids[2], handlers: handlers) {
            onEvent(.shareLinkTapped)
        }
    }

    /// Moves VoiceOver to `Continue` at the end, on the next main-queue turn
    /// (as `SkyTitle` does), never in the pass that inserts the button.
    private func focusContinueIfEnded() {
        DispatchQueue.main.async {
            if state.continueShown { continueFocused = true }
        }
    }

    // MARK: Clock

    private func run() async {
        #if DEBUG
        if let frozenTime {
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { state = WalkthroughScript.state(at: frozenTime) }
            startLoading()
            await loadTask?.value
            media.play(page: state.page)
            return
        }
        #endif
        guard !paused else { return }
        let run = runID
        // Every run starts from the first frame of the script.
        if state != WalkState() {
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { state = WalkState() }
            epoch += 1
        }
        firstFrameAt = nil
        if voiceOver { onEvent(.continueAvailable) }
        // A restart ALWAYS calls `media.load()`: it waits for a pass that
        // still runs, then rebuilds the players that were released.
        startLoading(force: reloadOnRun)
        reloadOnRun = false

        // Start on video 1's first frame, or after 3 s with its poster (the
        // video keeps loading: a stream may need that long).
        // `play(page:)` before the player exists is fine: the loader starts
        // a player for the active page when it arrives (also after 3 s).
        media.play(page: 0)
        let clock = ContinuousClock()
        let appeared = clock.now
        let deadline = appeared + .seconds(3)
        // A load that settled with no videos at all skips at once (the clean skip below), not after the 3 s.
        while !media.ready[0], !media.settledEmpty, clock.now < deadline {
            do { try await Task.sleep(for: .milliseconds(25)) } catch { return }
        }
        if Task.isCancelled || run != runID { return }
        if media.ready[0] {
            let ms = (clock.now - appeared).components
            onEvent(.started(firstFrameMs: Int(ms.seconds * 1000 + ms.attoseconds / 1_000_000_000_000_000)))
        } else if media.posters[0] == nil {
            // No frame and no poster: a demo over empty tiles would look
            // broken. The flow skips the walk-through (and counts K5). The
            // load stops on disappear, once the flow has left this screen.
            onEvent(.unplayable)
            return
        } else if reportedMissing.insert(0).inserted {
            onEvent(.mediaFailed)
        }
        media.play(page: 0)

        // One clock for the rings, the presses and the effects: if the main
        // thread stalls at a beat, every later beat moves by the same amount,
        // so a ring and its press keep their spacing.
        let firstFrame = clock.now
        firstFrameAt = firstFrame
        var start = firstFrame
        for entry in WalkthroughScript.beats {
            let due = start + .seconds(entry.at)
            do {
                try await Task.sleep(until: due, clock: clock)
            } catch { return }
            if Task.isCancelled || run != runID { return }
            let late = clock.now - due
            if late > .milliseconds(50) { start += late }
            withAnimation(WalkthroughScript.animation(for: entry.beat, reduceMotion: reduceMotion)) {
                WalkthroughScript.apply(entry.beat, to: &state)
            }
            sideEffects(of: entry.beat, firstFrame: firstFrame, clock: clock, run: run)
        }
    }

    private func sideEffects(of beat: WalkBeat, firstFrame: ContinuousClock.Instant,
                             clock: ContinuousClock, run: Int) {
        switch beat {
        case .step(let step):
            onEvent(.stepReached(step))
            if step != .delete {
                AccessibilityNotification.Announcement(step.pillWords).post()
            }
        case .page(let n):
            media.play(page: n)
            if n > 0 {
                // Free the page that left after its scroll (0.45 s) AND the
                // pill change that follows it (0.35 s later, 0.50 long), so
                // the player teardown never lands inside either.
                releaseTask?.cancel()
                releaseTask = Task {
                    do { try await Task.sleep(for: .milliseconds(950)) } catch { return }
                    guard run == runID else { return }
                    media.release(page: n - 1)
                }
            }
            if !media.ready[n], !reportedMissing.contains(n) {
                reportedMissing.insert(n)
                onEvent(.mediaFailed)
            }
        case .binSheet(let open):
            // The real feed pauses the video under the Bin.
            if open { media.pauseAll() } else { media.play(page: state.page) }
        case .presentShare:
            // The end of the demo: Continue and the share link show. The
            // sheet opens only when the person taps the link.
            if frozenTime == nil { finishWalkthrough(firstFrame: firstFrame, clock: clock) }
        default:
            break
        }
    }

    /// Shows `Continue` and reports the end once (the flow ignores a second).
    private func finishWalkthrough(firstFrame: ContinuousClock.Instant, clock: ContinuousClock) {
        guard !state.continueShown else { return }
        withAnimation(WalkthroughScript.continueAnimation(reduceMotion: reduceMotion)) {
            state.continueShown = true
        }
        // The real time since the first frame, stalls included (F7).
        let seconds = (clock.now - firstFrame).components.seconds
        onEvent(.ended(secondsFromFirstFrame: Int(seconds), linkVisible: media.ids.count >= 3))
    }

    /// Stops this view's own load, so a slow PhotoKit request does not
    /// compete with the feed's first video.
    private func stopLoading() {
        loadTask?.cancel()
        loadTask = nil
    }

    private func startLoading(force: Bool = false) {
        guard loadTask == nil || force else { return }
        loadToken += 1
        let token = loadToken
        // A forced call does not cancel the old task: `media.load()` waits for
        // the running pass and then runs another one.
        loadTask = Task {
            await media.load()
            if loadToken == token { loadTask = nil }
        }
    }

    /// Leaving the app stops the demo; coming back starts it again at video 1.
    /// After the end, the end stays (Continue up) and nothing restarts.
    private func handle(_ phase: ScenePhase) {
        guard frozenTime == nil else { return }
        switch phase {
        case .background where state.continueShown:
            media.pauseAll()
            resumeAfterEnd = true
        case .active where resumeAfterEnd:
            resumeAfterEnd = false
            media.play(page: state.page)
        case .background:
            paused = true
            leftApp = true
            runID += 1
            releaseTask?.cancel()
            releaseTask = nil
            media.pauseAll()
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { state = WalkState() }
            epoch += 1
        case .active:
            guard leftApp else { return }
            leftApp = false
            paused = false
            // `reportedMissing` stays: a page counted once is not counted again.
            media.reset()
            reloadOnRun = true
            onEvent(.restarted)
            runID += 1
        default:
            break
        }
    }
}

// MARK: - Pill

/// One white pill that names the step. Its width follows the words (the
/// widths are measured up front, so the change animates with the step);
/// the words swap with a 2 pt blur, old up, new from below.
struct WalkthroughPill: View {
    let step: WalkthroughStep

    @State private var widths: [WalkthroughStep: CGFloat] = [:]
    @State private var columnWidth: CGFloat = 0
    /// Reads the text size the creator caps (`WalkthroughScreen.pillLimit`).
    @ScaledMetric(relativeTo: .headline) private var iconSize: CGFloat = WalkthroughLayout.pillIconBase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var focused: Bool

    private static let steps = WalkthroughLayout.pillSteps
    private static let chromeInset = WalkthroughLayout.pillChromeInset

    private var contentWidth: CGFloat? {
        guard let natural = widths[step] else { return nil }
        guard columnWidth > Self.chromeInset else { return natural }
        return min(natural, columnWidth - Self.chromeInset)
    }

    var body: some View {
        ZStack {
            words(step, measuring: false)
                .id(step)
                .transition(swap)
        }
        .frame(width: contentWidth)
        .featurePillChrome()
        .background {
            // Every step's natural width, measured once and kept, hidden.
            ZStack {
                ForEach(Self.steps, id: \.self) { s in
                    words(s, measuring: true)
                        .hidden()
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { widths[s] = $0 }
                }
            }
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(step.pillWords))
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("onboarding_title_walkthrough")
        .accessibilityFocused($focused)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { columnWidth = $0 }
        .onAppear { DispatchQueue.main.async { focused = true } }
    }

    private func words(_ s: WalkthroughStep, measuring: Bool) -> some View {
        HStack(spacing: 8) {
            if s.usesCloudIcon {
                KeepCloudGlyph(isOn: false, width: iconSize * 1.2, offColor: OnboardingStyle.navy)
            } else {
                ForEach(s.pillIcons, id: \.self) { name in
                    Image(systemName: name)
                        .font(.system(size: iconSize))
                }
            }
            Text(s.pillWords)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(measuring ? 1 : 0.6)
        }
        .foregroundStyle(OnboardingStyle.navy)
        .fixedSize(horizontal: measuring, vertical: false)
    }

    private var swap: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: AnyTransition(WordsSwap()).animation(WalkMotion.out(0.25).delay(0.08)),
            removal: AnyTransition(WordsSwap()).animation(WalkMotion.out(0.15)))
    }
}

/// Words leave up and arrive from below, 4 pt, with a 2 pt blur (never more).
private struct WordsSwap: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .opacity(phase.isIdentity ? 1 : 0)
            .blur(radius: phase.isIdentity ? 0 : 2)
            .offset(y: phase == .willAppear ? 4 : (phase == .didDisappear ? -4 : 0))
    }
}

// MARK: - Previews

#if DEBUG
private struct WalkthroughPreviewShell: View {
    let width: CGFloat
    let height: CGFloat
    let time: Double?

    var body: some View {
        ZStack {
            SkyBackground(step: 0, drifts: false)
            WalkthroughScreen(isBusy: false, onButton: { _ in }, onEvent: { _ in }, previewTime: time)
        }
        .frame(width: width, height: height)
        .preferredColorScheme(.light)
    }
}

#Preview("Walk-through, live", traits: .fixedLayout(width: 402, height: 874)) {
    WalkthroughPreviewShell(width: 402, height: 874, time: nil)
}

#Preview("Walk-through at 10 s (Bin open)", traits: .fixedLayout(width: 402, height: 874)) {
    WalkthroughPreviewShell(width: 402, height: 874, time: 10)
}

#Preview("Walk-through end, 375 x 667", traits: .fixedLayout(width: 375, height: 667)) {
    WalkthroughPreviewShell(width: 375, height: 667, time: 27)
}
#endif
