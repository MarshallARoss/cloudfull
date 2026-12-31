//
//  BinGoalCard.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// The card at the top of the bin list: how far this bin takes the person toward the next plan or the near goal.
/// White bar and white text on the dark card.
struct BinGoalCard: View {
    let card: NextPlanMath.BinCard
    let pendingBytes: Int64

    private var rightLabel: String {
        if card.isPlan, let tier = card.tier { return ClearedCopy.plan(tier.displaySize) }
        return ClearedCopy.cleared(SavingsCopy.gb(card.goalGB ?? 25))
    }

    private var now: String { String(localized: "Now", comment: "Bin card: the start of the bar.") }
    private var title: String { String(localized: "Empty it to get closer", comment: "Bin card title above the bar.") }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.footnote.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text(Fmt.bytes(pendingBytes))
                    .font(.footnote.weight(.bold))
                    .monospacedDigit()
            }
            ClearedBar(fraction: card.fraction, track: .white.opacity(0.3), fill: .white)
                .frame(height: 8)
            HStack(alignment: .firstTextBaseline) {
                Text(now)
                Spacer(minLength: 8)
                Text(rightLabel).multilineTextAlignment(.trailing)
            }
            .font(.caption2.weight(.medium))
        }
        .foregroundStyle(.white)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(OnboardingStyle.navy))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(Fmt.bytes(pendingBytes)). \(now), \(rightLabel)")
        .accessibilityIdentifier("bin_goal_card")
        .environment(\.colorScheme, .dark)
    }
}
