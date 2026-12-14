//
//  WalkthroughScreen.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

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
    static let dotsTop: CGFloat = 22
    static let dotSize: CGFloat = 8
    /// The least space kept between the dots and `Continue`.
    static let dotsBottomGap: CGFloat = 16

    /// Space under the region top that is not the card: the gap above it and
    /// the dots below it.
    static let regionChrome: CGFloat = cardTop + dotsTop + dotSize + dotsBottomGap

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

    /// The halo band outside every ring border.
    static let halo: CGFloat = 8

    /// The card's scale: 1 when it fits, smaller on a short phone. Never
    /// larger than the design, never below 0.3 (huge text on a tiny screen).
    static func cardScale(available: CGFloat, width: CGFloat = .infinity) -> CGFloat {
        max(0.3, min(1, available / cardSize.height, width / cardSize.width))
    }

    /// The height left for the card on a screen, by the same column the view
    /// builds (used by the tests; the view measures its own region).
    static func cardAvailableHeight(screenHeight: CGFloat, safeTop: CGFloat, safeBottom: CGFloat) -> CGFloat {
        let continueInset = OnboardingStyle.buttonHeight + 16
        let content = screenHeight - safeTop - safeBottom - continueInset
        let region = content - mascotTop - mascotHeight - pillTop - pillHeight
        return region - regionChrome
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
/// plays once (about 26 s), then shows `Continue` and waits. It does not
/// loop. The sky is drawn by the flow, not here.
struct WalkthroughScreen: View {
    let isBusy: Bool
    let onButton: (OnboardingButton) -> Void
    let onEvent: (WalkthroughReport) -> Void
    /// A fixed script time for previews; the DEBUG launch argument does the
    /// same in the app.
    let previewTime: Double?

    init(isBusy: Bool,
         onButton: @escaping (OnboardingButton) -> Void,
         onEvent: @escaping (WalkthroughReport) -> Void,
         previewTime: Double? = nil) {
        self.isBusy = isBusy
        self.onButton = onButton
        self.onEvent = onEvent
        self.previewTime = previewTime
    }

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
    /// The app left after the end: on return, keep the end and play on.
    @State private var resumeAfterEnd = false

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @AccessibilityFocusState private var continueFocused: Bool

    private var frozenTime: Double? { previewTime ?? WalkthroughLaunch.frozenTime }

    private var scale: CGFloat {
        // Before the first measure, draw at full size (no zero scale).
        guard regionHeight > 0, regionWidth > 0 else { return 1 }
        return WalkthroughLayout.cardScale(available: regionHeight - WalkthroughLayout.regionChrome,
                                           width: regionWidth - 32)
    }

    var body: some View {
        VStack(spacing: 0) {
            CloudMascot(width: WalkthroughLayout.mascotWidth, floats: false)
                .padding(.top, WalkthroughLayout.mascotTop)
            WalkthroughPill(step: state.pill)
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
        .task(id: runID) { await run() }
        .onChange(of: scenePhase) { _, phase in handle(phase) }
        .onChange(of: voiceOver) { _, on in
            if on, frozenTime == nil { onEvent(.continueAvailable) }
        }
        .onDisappear {
            media.pauseAll()
            stopLoading()
        }
    }

    // MARK: Stage

    private var stage: some View {
        let s = scale
        return VStack(spacing: 0) {
            WalkthroughCard(state: state, media: media, frozenTime: frozenTime)
                .id(epoch)
                .scaleEffect(s, anchor: .top)
                .frame(width: WalkthroughLayout.cardSize.width * s,
                       height: WalkthroughLayout.cardSize.height * s,
                       alignment: .top)
            dots
                .padding(.top, WalkthroughLayout.dotsTop)
        }
        .padding(.top, WalkthroughLayout.cardTop)
        .contentShape(Rectangle())
        .onTapGesture {
            // Watch-only: a tap does nothing but is counted (K2).
            if !state.continueShown { onEvent(.tapDuringPlay(state.pill)) }
        }
    }

    /// Three dots for the three videos; one navy dot slides with the page.
    private var dots: some View {
        let size = WalkthroughLayout.dotSize
        return ZStack(alignment: .leading) {
            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .fill(reduceMotion && i == state.page ? OnboardingStyle.navy : Color.white.opacity(0.7))
                        .frame(width: size, height: size)
                }
            }
            if !reduceMotion {
                Circle()
                    .fill(OnboardingStyle.navy)
                    .frame(width: size, height: size)
                    .offset(x: CGFloat(state.page) * (size + 8))
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: Continue

    /// Always the height of the button, so nothing moves when it appears.
    private var continueArea: some View {
        ZStack {
            Text("Continue")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: OnboardingStyle.buttonHeight)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .hidden()
                .accessibilityHidden(true)
            // VoiceOver: Continue from the start; the demo still plays.
            if state.continueShown || voiceOver {
                Button("Continue") {
                    stopLoading()
                    onButton(.continue)
                }
                    .buttonStyle(SkyPrimaryButtonStyle())
                    .disabled(isBusy)
                    .accessibilityIdentifier("onboarding_walkthrough_continue")
                    .accessibilityFocused($continueFocused)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 16)))
            }
        }
        .padding(.horizontal, OnboardingStyle.columnInset)
        .frame(maxWidth: OnboardingStyle.maxColumnWidth)
        .frame(maxWidth: .infinity)
        .padding(.bottom, 16)
    }

    // MARK: Clock

    private func run() async {
        if let frozenTime {
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { state = WalkthroughScript.state(at: frozenTime) }
            startLoading()
            await loadTask?.value
            media.play(page: state.page)
            return
        }
        guard !paused else { return }
        if voiceOver { onEvent(.continueAvailable) }
        startLoading()

        // Start on video 1's first frame, or after 3 s with its poster.
        let clock = ContinuousClock()
        let appeared = clock.now
        let deadline = appeared + .seconds(3)
        var playing = false
        while !media.ready[0], clock.now < deadline {
            if !playing, media.players[0] != nil {
                media.play(page: 0)
                playing = true
            }
            do { try await Task.sleep(for: .milliseconds(25)) } catch { return }
        }
        if Task.isCancelled { return }
        if media.ready[0] {
            let ms = (clock.now - appeared).components
            onEvent(.started(firstFrameMs: Int(ms.seconds * 1000 + ms.attoseconds / 1_000_000_000_000_000)))
        } else if media.posters[0] == nil {
            // No frame and no poster: a demo over empty tiles would look
            // broken. The flow skips the walk-through (and counts K5).
            stopLoading()
            onEvent(.unplayable)
            return
        } else {
            reportedMissing.insert(0)
            onEvent(.mediaFailed)
        }
        media.play(page: 0)

        let start = clock.now
        for entry in WalkthroughScript.beats {
            do {
                try await Task.sleep(until: start + .seconds(entry.at), clock: clock)
            } catch { return }
            withAnimation(WalkthroughScript.animation(for: entry.beat, reduceMotion: reduceMotion)) {
                WalkthroughScript.apply(entry.beat, to: &state)
            }
            sideEffects(of: entry.beat, start: start, clock: clock)
        }
    }

    private func sideEffects(of beat: WalkBeat, start: ContinuousClock.Instant, clock: ContinuousClock) {
        switch beat {
        case .step(let step):
            onEvent(.stepReached(step))
            if step != .delete {
                AccessibilityNotification.Announcement(step.pillWords).post()
            }
        case .page(let n):
            media.play(page: n)
            if n > 0 {
                // Free the page that left, once its scroll has finished.
                Task {
                    try? await Task.sleep(for: .milliseconds(500))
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
        case .continueShown:
            let seconds = (clock.now - start).components.seconds
            onEvent(.ended(secondsFromFirstFrame: Int(seconds)))
            DispatchQueue.main.async { continueFocused = true }
        default:
            break
        }
    }

    /// Stops this view's own load, so a slow PhotoKit request does not
    /// compete with the feed's first video.
    private func stopLoading() {
        loadTask?.cancel()
        loadTask = nil
    }

    private func startLoading() {
        guard loadTask == nil else { return }
        loadTask = Task {
            await media.load()
            loadTask = nil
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
            media.pauseAll()
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { state = WalkState() }
            epoch += 1
        case .active:
            guard leftApp else { return }
            leftApp = false
            paused = false
            reportedMissing = []
            media.reset()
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
    @ScaledMetric(relativeTo: .headline) private var iconSize: CGFloat = 20
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var focused: Bool

    private static let steps: [WalkthroughStep] = [.delete, .shrink, .emptyBin, .photosSettings, .share, .keep]
    /// `featurePillChrome` puts 18 pt on each side.
    private static let chromeInset: CGFloat = 36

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
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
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
