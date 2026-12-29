//
//  ClipView.swift
//  CloudfullClip
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import StoreKit
import SwiftUI

/// Screen 18. The sky, the cloud and the pinned button area are the app's own files.
struct ClipView: View {
    @ObservedObject var model: ClipModel

    @State private var compact = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var scale: CGFloat = 1

    var body: some View {
        ZStack {
            SkyBackground(step: 0, drifts: false)
            OnboardingScaffold(layout: .hero, solidButtonArea: true) {
                CloudMascot(width: compact ? 150 : 190)
                    // The picture's column sits lower than the scaffold's hero start.
                    .padding(.top, compact ? 0 : 36)
                    .padding(.bottom, compact ? 12 : 16)
                title
                    .padding(.bottom, 14)
                BalancedText(text: String(localized: "Get the app. Your month waits inside.",
                                          comment: "App Clip screen: the line under the title."))
                    .font(.body.leading(.tight))
                    .foregroundStyle(OnboardingStyle.body)
            } buttons: {
                Button {
                    model.getApp()
                } label: {
                    Text("Get the app", comment: "App Clip screen: the main button.")
                }
                .buttonStyle(ClipButtonStyle())
                .accessibilityIdentifier("clip_get_app")
            }
        }
        .onGeometryChange(for: Bool.self) { OnboardingLayout.isCompact(containerHeight: $0.size.height) } action: { compact = $0 }
        // The sky look is light whatever the system appearance.
        .preferredColorScheme(.light)
        .appStoreOverlay(isPresented: $model.showsStore) {
            SKOverlay.AppClipConfiguration(position: .bottom)
        }
    }

    /// The title sizes that are tried for the two forced lines, as parts of the full size.
    private static let titleSteps: [CGFloat] = [1, 0.9, 0.82, 0.74]

    /// The two forced lines, a little smaller for a long language, so no word is left alone and no
    /// Japanese word breaks. At a large text size, or when nothing fits, the same words flow free.
    private var title: some View {
        let forced = String(localized: "Your friend gave\nyou a free month",
                            comment: "App Clip screen: the title, two lines.")
        let size = (compact ? 32 : 38) * scale
        return Group {
            if typeSize <= .large {
                ViewThatFits(in: .horizontal) {
                    ForEach(Self.titleSteps, id: \.self) { step in
                        Text(forced)
                            .font(.system(size: size * step, weight: .black))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    BalancedText(text: Self.flowing(forced))
                }
            } else {
                BalancedText(text: Self.flowing(forced))
            }
        }
        .font(.system(size: size, weight: .black))
        .tracking(-0.8)
        .lineSpacing(-0.8)
        .foregroundStyle(OnboardingStyle.navy)
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// The text without its forced break. Chinese and Japanese take no space there.
    private static func flowing(_ text: String) -> String {
        let parts = text.components(separatedBy: "\n")
        return parts.dropFirst().reduce(parts[0]) { line, next in
            // Hiragana to the end of the CJK ideographs. Korean is outside this range and keeps its spaces.
            let joinsTight = line.unicodeScalars.last.map { (0x3040...0x9FFF).contains($0.value) } ?? false
            return line + (joinsTight ? "" : " ") + next
        }
    }
}

/// The navy capsule of the app's main button (`SkyPrimaryButtonStyle`), without the app's other parts.
private struct ClipButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: OnboardingStyle.buttonHeight)
            .background(Capsule().fill(OnboardingStyle.navy))
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.85 : 1)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}
