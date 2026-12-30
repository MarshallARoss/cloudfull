//
//  ReferralParts.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// The white row with the gift (pictures 23, 29, 35, 40, 41). The screen sets its width: in the pictures it is
/// 4 pt wider than the buttons on each side.
struct GiftRow: View {
    let title: String
    let action: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .headline) private var scale: CGFloat = 1

    var body: some View {
        Button(action: action) {
            Group {
                if typeSize.isAccessibilitySize {
                    // The largest text sizes: two lines and no icons, so no line holds one or two words alone.
                    Text(BalancedText.balanced(title, lines: 2) ?? title)
                        .font(.system(size: 18 * scale, weight: .heavy))
                        .lineLimit(2)
                        .minimumScaleFactor(0.4)
                        .multilineTextAlignment(.center)
                } else {
                    HStack(spacing: 14) {
                        Image(systemName: "gift")
                            .font(.system(size: 19 * scale, weight: .semibold))
                            .accessibilityHidden(true)
                        Text(title)
                            .font(.system(size: 18 * scale, weight: .heavy))
                            .tracking(-0.3)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 15 * scale, weight: .bold))
                            .accessibilityHidden(true)
                    }
                }
            }
            .foregroundStyle(OnboardingStyle.navy)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 66)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.white))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("referral_gift_row")
    }
}

/// The white card with the counts (pictures 10, 12, 13, 33, 37, 42). Lifetime, $6.99 and family people see only
/// the first row: pass nil for the other two.
struct CountsCard: View {
    let joined: Int
    let paid: Int?
    let months: Int?

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    private var rows: [(id: String, label: String, value: Int)] {
        var rows = [(id: "joined", label: ReferralCopy.Share.friendsJoined, value: joined)]
        if let paid { rows.append((id: "paid", label: ReferralCopy.Share.friendsPaid, value: paid)) }
        if let months { rows.append((id: "months", label: ReferralCopy.Share.freeMonthsTotal, value: months)) }
        return rows
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 {
                    Rectangle()
                        .fill(OnboardingStyle.navy.opacity(0.12))
                        .frame(height: 1)
                        .padding(.top, 8)
                        .padding(.bottom, 7)
                }
                line(row.label, row.value)
                    .padding(.vertical, 5)
                    .padding(.horizontal, 2)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(row.label)
                    .accessibilityValue(row.value.formatted())
                    .accessibilityIdentifier("referral_count_\(row.id)")
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: OnboardingStyle.listCardRadius, style: .continuous).fill(Color.white))
    }

    /// Label left, number right. A label that does not fit beside its number gets its own lines.
    private func line(_ label: String, _ value: Int) -> some View {
        let number = Text(value.formatted())
            .font(.system(size: 26 * scale, weight: .black))
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                Text(label).fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                number
            }
            VStack(spacing: 4) {
                BalancedText(text: label)
                number
            }
            .frame(maxWidth: .infinity)
        }
        .font(.system(size: 18 * scale, weight: .semibold))
        .foregroundStyle(OnboardingStyle.navy)
    }
}

// MARK: - The frame of the full screens

/// Every referral full screen: the sky, the content in the middle, the buttons at the bottom (the onboarding
/// scaffold). In the pictures the middle of the content is the middle of the space above 170 pt from the bottom.
/// Content that does not fit scrolls.
struct ReferralScreenScaffold<Content: View, Buttons: View>: View {
    let identifier: String
    @ViewBuilder let content: Content
    @ViewBuilder let buttons: Buttons

    /// The height under the status bar, down to the bottom edge of the screen.
    @State private var height: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ZStack {
            SkyBackground(step: 0, drifts: false)
            OnboardingScaffold(layout: .top, solidButtonArea: true, softButtonEdge: true) {
                VStack(spacing: 0) { content }
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 20)
                    // 170 pt stay free at the bottom. The scaffold adds 24 pt above and 16 pt below, and 4 pt less
                    // keeps a short screen from scrolling.
                    .frame(minHeight: typeSize.isAccessibilitySize ? 0 : max(0, height - 198))
            } buttons: {
                buttons
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.height + $0.safeAreaInsets.bottom } action: { height = $0 }
        .background(OnboardingStyle.sky.ignoresSafeArea())
        .environment(\.colorScheme, .light)
        // Dark status bar text on the sky, as on the streak screen.
        .preferredColorScheme(.light)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier(identifier)
    }
}

/// The cloud over a title. It does not move.
struct ReferralCloud: View {
    var width: CGFloat = 170
    @Environment(\.onboardingCompact) private var compact

    var body: some View {
        CloudMascot(width: compact ? width * 0.7 : width)
            .padding(.bottom, compact ? 12 : 18)
    }
}

/// A title with the line breaks of the picture. A line never breaks a second time: the whole title gets smaller
/// instead, so no line holds one or two words alone. `gift`: the larger headline of the gift and share screens.
struct ReferralTitle: View {
    let text: String
    var gift = false
    /// The line distance of the pictures, as a part of the font's size.
    static let lineHeight: CGFloat = 1.05

    private var lines: Int { text.components(separatedBy: "\n").count }

    var body: some View {
        SkyTitle(text: text, size: gift ? .gift : .large, identifier: "referral_title")
            // SwiftUI ignores a negative line spacing, so the line height is set. It shrinks with the text.
            .lineHeight(.multiple(factor: Self.lineHeight))
            .lineLimit(lines)
            .minimumScaleFactor(0.5)
            .padding(.bottom, 20)
    }
}

/// The text under a title. Each line of the picture stays one line when it fits, else it wraps in balanced lines.
struct ReferralBody: View {
    let text: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 4) {
            ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                if line.contains(" ") || typeSize.isAccessibilitySize {
                    BalancedText(text: line)
                } else {
                    // No spaces (Japanese, Chinese): a free wrap could leave one sign alone.
                    Text(line).lineLimit(1).minimumScaleFactor(0.6)
                }
            }
        }
        .font(.body)
        .lineSpacing(2)
        .foregroundStyle(OnboardingStyle.body)
        .multilineTextAlignment(.center)
        // In the pictures the lines are wider than the buttons.
        .padding(.horizontal, -10)
        .padding(.bottom, 22)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("referral_body")
    }
}

/// The navy button, the lowest one. While it waits it shows its progress and takes no second tap.
struct ReferralMainButton: View {
    let title: String
    var busy = false
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .opacity(busy ? 0 : 1)
                .overlay { if busy { ProgressView().tint(.white) } }
        }
        .buttonStyle(SkyPrimaryButtonStyle())
        .disabled(busy)
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier)
    }
}

/// The white button, above the navy one.
struct ReferralSecondButton: View {
    let title: String
    var disabled = false
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(title, action: action)
            .buttonStyle(SkySecondaryButtonStyle())
            .disabled(disabled)
            .accessibilityIdentifier(identifier)
    }
}

// MARK: - Seen

/// Calls `action` one time, after the view was 0.5 s on the screen with the app in front.
private struct ReferralSeenModifier: ViewModifier {
    let action: @MainActor () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var done = false

    func body(content: Content) -> some View {
        content.task(id: scenePhase) {
            guard !done, scenePhase == .active else { return }
            try? await Task.sleep(for: .seconds(SeenRule.seconds))
            guard !Task.isCancelled, !done, ForegroundRule.mayRunNow else { return }
            done = true
            action()
        }
    }
}

extension View {
    func referralSeen(_ action: @escaping @MainActor () -> Void) -> some View {
        modifier(ReferralSeenModifier(action: action))
    }
}

/// An alert with one of the lines of the code box and the button OK.
struct ReferralAlert: Identifiable, Equatable {
    let id = UUID()
    let message: String
}

extension View {
    func referralAlert(_ alert: Binding<ReferralAlert?>) -> some View {
        self.alert(alert.wrappedValue?.message ?? "",
                   isPresented: Binding(get: { alert.wrappedValue != nil },
                                        set: { if !$0 { alert.wrappedValue = nil } })) {
            Button(PaywallCopy.alertOK) {}
        }
    }
}
