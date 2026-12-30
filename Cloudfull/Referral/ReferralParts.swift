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
            HStack(spacing: 14) {
                Image(systemName: "gift")
                    .font(.system(size: 19 * scale, weight: .semibold))
                    .accessibilityHidden(true)
                Group {
                    if typeSize.isAccessibilitySize {
                        BalancedText(text: title, alignment: .leading)
                    } else {
                        Text(title).lineLimit(1).minimumScaleFactor(0.6)
                    }
                }
                .font(.system(size: 18 * scale, weight: .heavy))
                .tracking(-0.3)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.system(size: 15 * scale, weight: .bold))
                    .accessibilityHidden(true)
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
