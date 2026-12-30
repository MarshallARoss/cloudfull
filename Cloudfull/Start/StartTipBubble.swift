//
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// One tip of path B: a white bubble with black text and a small arrow at the tool. It never takes a touch, so the
/// tool under it always works. VoiceOver skips it: every tool has its own label and hint. Only a DEBUG run with the
/// path argument (the UI tests) can find it, as `start_tip_<name>`.
struct StartTipBubble: View {
    enum Arrow { case leading, trailing, up, down, swipeUp }

    let tip: StartTip
    let arrow: Arrow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var nudged = false

    private static let isForTests: Bool = {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains { $0.hasPrefix(StartPathStore.launchArgument) }
        #else
        false
        #endif
    }()

    @ObservedObject private var cover = StreakCover.shared
    @ObservedObject private var sky = SkyCover.shared

    /// The tip hides while a streak message is up, and comes back after it.
    var body: some View {
        if !cover.pillUp && !sky.isUp { bubble }
    }

    private var bubble: some View {
        content
            .fixedSize()
            .offset(reduceMotion ? .zero : offset)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { nudged = true }
            }
            .onDisappear { nudged = false }
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tip.text)
            .accessibilityIdentifier("start_tip_\(tip.rawValue)")
            .accessibilityHidden(!Self.isForTests)
            .transition(.opacity)
    }

    @ViewBuilder private var content: some View {
        switch arrow {
        case .leading: HStack(spacing: -1) { triangle.rotationEffect(.degrees(-90)).frame(width: 9, height: 16); label }
        case .trailing: HStack(spacing: -1) { label; triangle.rotationEffect(.degrees(90)).frame(width: 9, height: 16) }
        case .up: VStack(spacing: -1) { triangle.frame(width: 16, height: 9); label }
        case .down: VStack(spacing: -1) { label; triangle.rotationEffect(.degrees(180)).frame(width: 16, height: 9) }
        case .swipeUp: label
        }
    }

    private var label: some View {
        HStack(spacing: 6) {
            if arrow == .swipeUp { Image(systemName: "arrow.up").font(.system(size: 14, weight: .bold)) }
            Text(tip.text).font(.system(size: 14, weight: .bold))
        }
        .foregroundStyle(.black)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
    }

    private var triangle: some View {
        StartTipTriangle().fill(.white).frame(width: 16, height: 9)
    }

    private var offset: CGSize {
        guard nudged else { return .zero }
        switch arrow {
        case .leading: return CGSize(width: -5, height: 0)
        case .trailing: return CGSize(width: 5, height: 0)
        case .up, .swipeUp: return CGSize(width: 0, height: -5)
        case .down: return CGSize(width: 0, height: 5)
        }
    }
}

private struct StartTipTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.midX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            p.closeSubpath()
        }
    }
}
