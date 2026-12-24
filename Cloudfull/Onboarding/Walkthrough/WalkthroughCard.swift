//
//  WalkthroughCard.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// The video card of the walk-through: the person's own three videos with
/// the REAL rail, Bin capsule and mode control in a "do nothing" state, plus
/// a look-alike of the Bin sheet. The share step uses the app's real
/// share sheet, which the screen presents; the scrim dims the card then.
///
/// Built in design units (306 x 513, MOTION coordinates); the screen scales
/// it as one piece. Z-order (MOTION 5.5): pages (video, rail, chip) ->
/// fixed chrome (Bin, mode control) -> scrim -> Bin sheet ->
/// ring overlay (after the clip, so it is never cut).
struct WalkthroughCard: View {
    let state: WalkState
    @ObservedObject var media: WalkthroughMedia
    /// The script time of a DEBUG still, or nil when live.
    var frozenTime: Double? = nil
    /// The iCloud download of video 3 for the real share, 0 to 1; nil when
    /// none runs. Shown as the feed shows it: a ring in the Share slot.
    var shareDownload: Double? = nil
    /// The share's callout (the feed's words), over the rail.
    var callout: String? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var modeSpace

    private static let size = WalkthroughLayout.cardSize
    /// Dark fills under each page until its poster or video arrives.
    private static let pageFills: [Color] = [
        Color(red: 0x2B / 255, green: 0x2F / 255, blue: 0x3A / 255),
        Color(red: 0x3A / 255, green: 0x2F / 255, blue: 0x2B / 255),
        Color(red: 0x2B / 255, green: 0x3A / 255, blue: 0x33 / 255),
    ]
    static let sheetFill = Color(red: 0x1C / 255, green: 0x1C / 255, blue: 0x1E / 255)
    private static let doneBlue = Color(red: 0x0A / 255, green: 0x84 / 255, blue: 0xFF / 255)

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: WalkthroughLayout.cardRadius, style: .continuous)
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                page(i)
                    .offset(y: reduceMotion ? 0 : CGFloat(i - state.page) * Self.size.height)
                    .opacity(reduceMotion ? (i == state.page ? 1 : 0) : 1)
            }
            binCapsule
            modeControl
            // The scrim has its own curve: OUT 0.30 in, DRAWER 0.30 out
            // (MOTION 4.4 / 4.6), not the sheet's spring.
            Color.black
                .opacity(scrimOn ? 0.35 : 0)
                .animation(reduceMotion ? WalkMotion.reduced
                           : (scrimOn ? WalkMotion.out(0.30) : WalkMotion.drawer(0.30)),
                           value: scrimOn)
            binSheet
            calloutView
        }
        .animation(.easeInOut(duration: 0.2), value: callout)
        .frame(width: Self.size.width, height: Self.size.height)
        .clipShape(shape)
        .background {
            shape.fill(Color.black)
                .shadow(color: .black.opacity(0.18), radius: 16, x: 0, y: 12)
        }
        .overlayPreferenceValue(WalkTargetKey.self) { anchors in
            TapRingLayer(anchors: anchors, tokens: state.ringTokens,
                         frozenTime: frozenTime, reduceMotion: reduceMotion)
        }
        .environment(\.colorScheme, .dark)
        .dynamicTypeSize(.large)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Your videos, a demo of Cloudfull")
    }

    private var scrimOn: Bool { state.binSheetOpen || state.shareSheetOpen }

    // MARK: Pages

    private func page(_ i: Int) -> some View {
        ZStack(alignment: .topLeading) {
            video(i)
            rail(i)
                .position(WalkthroughLayout.railCentre)
            if i == 1, state.chipShown {
                chip
                    .padding(.leading, 14)
                    .padding(.top, 14)
                    .transition(chipTransition)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    private func video(_ i: Int) -> some View {
        ZStack {
            Self.pageFills[i]
            if let player = media.players[i] {
                PlayerLayerView(player: player,
                                onReadyForDisplay: { media.setReady($0, page: i) },
                                attach: true,
                                fillsScreen: true)
            }
            // Above the (black) player layer, below the poster: the poster
            // still covers it, and `showsWaitSpinner` decides alone.
            WaitSpinner(hasPoster: media.posters[i] != nil,
                        isReady: media.ready[i],
                        isSettledEmpty: media.settledEmpty(slot: i))
            if let poster = media.posters[i] {
                // Shown until the layer has a frame, then it fades away (as
                // `PlayerPageView` does). The video is never scaled here.
                Image(uiImage: poster)
                    .resizable()
                    .scaledToFill()
                    .frame(width: Self.size.width, height: Self.size.height)
                    .clipped()
                    .opacity(media.ready[i] ? 0 : 1)
                    .animation(.easeOut(duration: 0.2), value: media.ready[i])
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipped()
    }

    // MARK: Rail (real `RailItemLayout` + rail constants, pretend state)

    private func rail(_ i: Int) -> some View {
        VStack(spacing: 0) {
            railSlot(lit: i == 2 && state.spotlight.contains(.keep), target: i == 2 ? .keep : nil) {
                RailItemLayout(label: String(localized: "Keep")) {
                    KeepCloudGlyph(isOn: state.keepFilled && i == 2, width: Rail.glyph,
                                   bounceToken: i == 2 ? (state.pressTokens[.keep] ?? 0) : 0,
                                   // The pretend tap is the keep press token, so the fill rises (0.45 s).
                                   // A frozen still never animates: the cloud is simply full.
                                   animationToken: (i == 2 && frozenTime == nil) ? (state.pressTokens[.keep] ?? 0) : 0)
                }
            }
            railSlot(lit: i == 2 && state.spotlight.contains(.share), target: i == 2 ? .share : nil) {
                RailItemLayout(label: String(localized: "Share")) {
                    if let fraction = shareDownload, i == 2 {
                        downloadRing(fraction)
                    } else {
                        glyph("arrowshape.turn.up.right", size: Rail.glyph)
                            .pressed(i == 2 ? .share : nil, card: self)
                    }
                }
            }
            railSlot(lit: false, target: nil) {
                RailItem(systemName: "plus.rectangle.on.rectangle", label: String(localized: "Album"), glyphSize: Rail.album)
            }
            railSlot(lit: i == 1 && state.spotlight.contains(.shrink), target: i == 1 ? .shrink : nil) {
                RailItemLayout(label: String(localized: "Shrink")) {
                    glyph("arrow.down.right.and.arrow.up.left", size: Rail.shrink)
                        .pressed(i == 1 ? .shrink : nil, card: self)
                }
            }
            railSlot(lit: i == 0 && state.spotlight.contains(.delete), target: i == 0 ? .delete : nil) {
                RailItemLayout(label: String(localized: "Delete")) {
                    glyph(state.deleteQueued && i == 0 ? "trash.fill" : "trash", size: Rail.trash)
                        .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                        .pressed(i == 0 ? .delete : nil, card: self)
                }
            }
        }
        // Long words in other languages ("Supprimer") shrink instead of ending in "…".
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .allowsHitTesting(false)
    }

    /// The feed's download ring (cloud glyph and progress), same numbers.
    private func downloadRing(_ fraction: Double) -> some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.3), lineWidth: 3)
            Circle()
                .trim(from: 0, to: max(fraction, 0.02))
                .stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.2), value: fraction)
            Image(systemName: "icloud.and.arrow.down")
                .font(.system(size: Rail.glyph * 0.55, weight: .medium))
        }
        .frame(width: Rail.hit - 6, height: Rail.hit - 6)
        .frame(width: Rail.hit, height: Rail.hit)
        .foregroundStyle(.white)
    }

    /// The feed's rail callout, above the rail.
    @ViewBuilder
    private var calloutView: some View {
        if let callout {
            Text(callout)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: 250)
                .feedGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .transition(.opacity)
                .frame(width: Self.size.width, height: Self.size.height, alignment: .topTrailing)
                .padding(.top, 100)
                .padding(.trailing, 12)
                .frame(width: Self.size.width, height: Self.size.height, alignment: .topTrailing)
                .allowsHitTesting(false)
        }
    }

    /// The glyph `RailItem` draws, so the press can scale the glyph alone
    /// (MOTION: the `.glyph` wrapper, not the label).
    private func glyph(_ name: String, size: CGFloat) -> some View {
        Image(systemName: name)
            .font(.system(size: size, weight: .medium))
    }

    /// One rail row: 56 pt tall (`Rail.itemHeight`), so the centres land on
    /// card y 197 / 253 / 309 / 365 / 421. Rest opacity 0.45, 1 when lit.
    private func railSlot<Content: View>(lit: Bool, target: WalkTarget?,
                                         @ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(width: WalkthroughLayout.railItemWidth, height: WalkthroughLayout.railItemHeight)
            .opacity(lit ? 1 : 0.45)
            .walkTarget(target)
    }

    fileprivate func press(_ target: WalkTarget) -> PressBounce {
        let stops = RingKeyframes.pressStops(for: target)
        return PressBounce(trigger: state.pressTokens[target] ?? 0, down: stops.down, over: stops.over,
                    frozenLocalTime: frozenTime.map { t in
                        WalkthroughScript.lastBeatTime(.press(target), atOrBefore: t).map { t - $0 } ?? -1
                    },
                    reduceMotion: reduceMotion)
    }

    // MARK: Chip

    private var chip: some View {
        Text("Turn a 4K video into HD")
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(OnboardingStyle.navy)
            .lineLimit(1)
            .fixedSize()
            .padding(.vertical, 5)
            .padding(.horizontal, 10)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.92)))
    }

    private var chipTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .opacity
                .combined(with: .scale(scale: 0.96, anchor: .leading))
                .combined(with: .offset(y: 4)),
            removal: .opacity.combined(with: .scale(scale: 0.98, anchor: .leading)))
    }

    // MARK: Fixed chrome

    /// The real Bin capsule (`BinCapsuleButton`), pretend: no action, no hits.
    private var binCapsule: some View {
        BinCapsuleButton(count: state.binCount, sizeText: nil) {}
            .allowsHitTesting(false)
            .modifier(press(.bin))
            .walkTarget(.bin)
            .padding(.top, 12)
            .padding(.trailing, 14)
            .frame(width: Self.size.width, height: Self.size.height, alignment: .topTrailing)
    }

    /// The chin mode control: the round button grows into the 3-tab capsule
    /// (one glass shape, `glassEffectID`), tabs from the real
    /// `ChinTabSegmentedControl.items`.
    private var modeControl: some View {
        let expanded = state.modeExpanded
        return ZStack(alignment: .bottomTrailing) {
            modeGlass(expanded: expanded)
            modeTabs(expanded: expanded)
                .padding(.bottom, 14)
            // The round button's fixed spot: the ring's target, present in
            // both states so the ring never loses it mid-leave.
            Image(systemName: ChinNavigation.glyph(for: .videos))
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.white)
                .modifier(ModeGlyphPress(trigger: state.pressTokens[.mode] ?? 0,
                                         frozenLocalTime: frozenTime.map { t in
                                             WalkthroughScript.lastBeatTime(.press(.mode), atOrBefore: t).map { t - $0 } ?? -1
                                         },
                                         reduceMotion: reduceMotion))
                .opacity(expanded ? 0 : 1)
                .blur(radius: expanded && !reduceMotion ? 2 : 0)
                .animation(reduceMotion ? WalkMotion.reduced
                           : (expanded ? WalkMotion.out(0.15) : WalkMotion.out(0.20).delay(0.05)),
                           value: expanded)
                .frame(width: 36, height: 36)
                .walkTarget(.mode)
                .padding(.bottom, 18)
        }
        .padding(.trailing, 10)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .bottomTrailing)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func modeGlass(expanded: Bool) -> some View {
        if reduceMotion {
            // Reduce Motion: a crossfade between round and capsule, no morph.
            ZStack(alignment: .bottomTrailing) {
                if expanded {
                    Color.clear.frame(width: 170, height: 44)
                        .feedGlass(in: Capsule())
                        .padding(.bottom, 14)
                        .transition(.opacity)
                } else {
                    Color.clear.frame(width: 36, height: 36)
                        .feedGlass(in: Circle())
                        .padding(.bottom, 18)
                        .transition(.opacity)
                }
            }
        } else {
            GlassEffectContainer {
                ZStack(alignment: .bottomTrailing) {
                    if expanded {
                        Color.clear.frame(width: 170, height: 44)
                            .feedGlass(in: Capsule())
                            .glassEffectID("mode", in: modeSpace)
                            .padding(.bottom, 14)
                    } else {
                        Color.clear.frame(width: 36, height: 36)
                            .feedGlass(in: Circle())
                            .glassEffectID("mode", in: modeSpace)
                            .padding(.bottom, 18)
                    }
                }
            }
        }
    }

    /// Videos (with the lens), Photos, Settings. They appear in the order the
    /// growing edge passes them (Settings, Photos, Videos) and clear first on
    /// collapse.
    private func modeTabs(expanded: Bool) -> some View {
        let items = ChinTabSegmentedControl.items
        return HStack(spacing: 0) {
            modeTab(items[0].symbolName, items[0].title, lens: true, delay: 0.24, expanded: expanded)
            HStack(spacing: 0) {
                modeTab(items[1].symbolName, items[1].title, lens: false, delay: 0.19, expanded: expanded)
                modeTab(items[2].symbolName, items[2].title, lens: false, delay: 0.14, expanded: expanded)
            }
            .walkTarget(.photosSettings)
        }
        .padding(4)
        .frame(width: 170, height: 44)
    }

    private func modeTab(_ symbol: String, _ title: String, lens: Bool, delay: Double, expanded: Bool) -> some View {
        VStack(spacing: 1) {
            Image(systemName: symbol)
                .font(.system(size: ChinTabItemContentView.glyphPointSize, weight: .medium))
            Text(title)
                .font(.system(size: ChinTabItemContentView.titlePointSize, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(.white)
        .frame(width: 54, height: 36)
        .background { if lens { Capsule().fill(Color.white.opacity(0.2)) } }
        .opacity(expanded ? 1 : 0)
        .blur(radius: expanded || reduceMotion ? 0 : 2)
        .animation(reduceMotion ? WalkMotion.reduced
                   : (expanded ? WalkMotion.out(0.25).delay(delay) : WalkMotion.out(0.15)),
                   value: expanded)
    }

    // MARK: Bin sheet look-alike (real Bin parts)

    private var binSheet: some View {
        let height: CGFloat = 282
        let open = state.binSheetOpen
        return VStack(spacing: 0) {
            Capsule().fill(Color.white.opacity(0.3))
                .frame(width: 36, height: 5)
                .padding(.top, 8)
            ZStack {
                Text("Bin")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                Text("Done")
                    .font(.system(size: 17))
                    .foregroundStyle(Self.doneBlue)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 16)
            }
            .frame(height: 22)
            .padding(.top, 9)
            Text(binSubtitle)
                .font(.system(size: 13))
                .foregroundStyle(Color.white.opacity(0.6))
                .lineLimit(1)
                .padding(.top, 6)
                .opacity(state.binItemsShown ? 1 : 0)
                .animation(reduceMotion ? WalkMotion.reduced : WalkMotion.out(0.20).delay(0.12),
                           value: state.binItemsShown)
            HStack(alignment: .top, spacing: -14) {
                binGroup(String(localized: "Deleted"), poster: media.posters[0], fill: Self.pageFills[0], delay: 0)
                binGroup(String(localized: "Shrunk"), poster: media.posters[1], fill: Self.pageFills[1], delay: 0.06)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
            // Like the real Bin: red words on the glass capsule. Inside this
            // card the chrome's `.tint(.red)` did not reach the label (it drew
            // white on grey in the simulator), so the label sets the same
            // system red itself; the glass, size and shape stay the real chrome.
            Button(role: .destructive) {} label: {
                Text("Empty Bin")
                    .foregroundStyle(Color.red)
                    .frame(maxWidth: .infinity)
            }
            .emptyBinButtonChrome()
            .allowsHitTesting(false)
            .modifier(press(.emptyBin))
            .walkTarget(.emptyBin)
            .padding(.horizontal, 20)
            .padding(.bottom, 22)
        }
        .frame(width: Self.size.width, height: height)
        .background(UnevenRoundedRectangle(topLeadingRadius: 20, topTrailingRadius: 20, style: .continuous)
            .fill(Self.sheetFill))
        .modifier(SheetPlacement(open: open, height: height, reduceMotion: reduceMotion))
        .frame(width: Self.size.width, height: Self.size.height, alignment: .bottom)
        .allowsHitTesting(false)
    }

    private var binSubtitle: String {
        guard media.binBytes > 0 else { return String(localized: "\(2) videos") }
        return BinCountLine.text(videoCount: 2, photoCount: 0, bytes: media.binBytes, estimated: true)
    }

    /// One section: the real `BinSectionHeader` over an 86 pt tile. The
    /// header carries its own 16 pt inset, so the group is 86 + 32 wide.
    private func binGroup(_ title: String, poster: UIImage?, fill: Color, delay: Double) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            BinSectionHeader(title: title)
            ZStack {
                fill
                if let poster {
                    Image(uiImage: poster).resizable().scaledToFill()
                }
            }
            .frame(width: 86, height: 86)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .padding(.leading, 16)
        }
        .frame(width: 118, alignment: .leading)
        .opacity(state.binItemsShown ? 1 : 0)
        .scaleEffect(state.binItemsShown || reduceMotion ? 1 : 0.92)
        .animation(reduceMotion ? WalkMotion.reduced : WalkMotion.out(0.25).delay(delay),
                   value: state.binItemsShown)
    }
}

// MARK: - Helpers

/// An in-card sheet: rises from the bottom edge (the beat's spring or
/// drawer curve), or fades in place under Reduce Motion. Always in the tree,
/// so its target anchors and staggers never depend on an insertion.
private struct SheetPlacement: ViewModifier {
    let open: Bool
    let height: CGFloat
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        content
            .offset(y: open || reduceMotion ? 0 : height)
            .opacity(reduceMotion ? (open ? 1 : 0) : 1)
    }
}

/// The mode button press: the idle glyph dims to 0.5, no scale.
private struct ModeGlyphPress: ViewModifier {
    let trigger: Int
    let frozenLocalTime: Double?
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        if let frozenLocalTime {
            let timeline = KeyframeTimeline(initialValue: 1.0) {
                RingKeyframes.modeGlyphPress(reduceMotion: reduceMotion)
            }
            content.opacity(frozenLocalTime < 0 ? 1 : timeline.value(time: frozenLocalTime))
        } else {
            content.keyframeAnimator(initialValue: 1.0, trigger: trigger) { view, opacity in
                view.opacity(opacity)
            } keyframes: { _ in
                RingKeyframes.modeGlyphPress(reduceMotion: reduceMotion)
            }
        }
    }
}

private extension View {
    /// The rail glyph press for `target`; nothing for a nil target.
    @ViewBuilder
    func pressed(_ target: WalkTarget?, card: WalkthroughCard) -> some View {
        if let target {
            modifier(card.press(target))
        } else {
            self
        }
    }
}


/// The system spinner on a page that has neither a poster nor a frame, so
/// the card never shows a bare grey fill. It shows after
/// `WalkthroughLayout.waitSpinnerDelay` and fades out when the first poster
/// (or frame) arrives.
private struct WaitSpinner: View {
    let hasPoster: Bool
    let isReady: Bool
    /// The slot has no video and none is coming (dead pick, or no id).
    let isSettledEmpty: Bool
    @State private var delayElapsed = false

    var body: some View {
        ZStack {
            if WalkthroughLayout.showsWaitSpinner(hasPoster: hasPoster, isReady: isReady, delayElapsed: delayElapsed, isSettledEmpty: isSettledEmpty) {
                ProgressView()
                    .controlSize(.large)
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }
        }
        .animation(.easeOut(duration: 0.2), value: hasPoster || isReady)
        .task {
            guard (try? await Task.sleep(for: WalkthroughLayout.waitSpinnerDelay)) != nil else { return }
            withAnimation(.easeIn(duration: 0.2)) { delayElapsed = true }
        }
    }
}
