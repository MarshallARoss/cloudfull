//
//  SavingsPathScreen.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// One screen of the savings path: its words and its one button. PLACEHOLDER (part 1): the words are real, the
/// layout, the pictures and the motion come with the screens of part 2.
struct SavingsPathScreen: View {
    let screen: OnboardingScreen
    let offer: SavingsOffer
    let isBusy: Bool
    let onButton: (OnboardingButton) -> Void

    var body: some View {
        OnboardingScaffold(layout: .top, solidButtonArea: true) {
            VStack(spacing: 16) {
                CloudMascot(width: 84)
                ForEach(Array(Self.lines(screen, offer: offer).enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.title2.weight(.heavy))
                        .foregroundStyle(OnboardingStyle.navy)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity)
        } buttons: {
            Button { onButton(.continue) } label: {
                Text(Self.buttonTitle(screen))
            }
            .buttonStyle(SkyPrimaryButtonStyle())
            .accessibilityIdentifier("onboarding_\(screen.rawValue)_button")
            .disabled(isBusy)
        }
    }

    /// The words of the screen, in reading order.
    static func lines(_ screen: OnboardingScreen, offer: SavingsOffer) -> [String] {
        let now = offer.month(offer.appleMonth)
        switch screen {
        case .savingsPay:
            return [SavingsCopy.payHeadline(offer.yearText)]
        case .savingsGoal:
            return [SavingsCopy.everyDay, SavingsCopy.fromPlan(now), SavingsCopy.toPlan(offer.month(offer.nextMonth)),
                    "\(SavingsCopy.today) · \(SavingsCopy.goal)"]
        case .savingsAmount:
            return [SavingsCopy.thatsSaving, offer.savingText, SavingsCopy.everyYear]
        case .savingsChat:
            return [SavingsCopy.canSave, SavingsCopy.savingEveryYear(offer.savingText), SavingsCopy.whatCost,
                    SavingsCopy.whatCharge, SavingsCopy.everyMonth(now), "\(offer.ourPrice) \(SavingsCopy.oneTime)"]
        case .savingsPile:
            return [SavingsCopy.appleCharges, SavingsCopy.weCharge]
        case .welcome, .whatItDoes, .howItWorks, .allowAccess, .walkthrough, .notifications, .subscribe:
            return []
        }
    }

    static func buttonTitle(_ screen: OnboardingScreen) -> String {
        switch screen {
        case .savingsPay: SavingsCopy.yikes
        case .savingsGoal: SavingsCopy.showSavings
        case .savingsAmount: SavingsCopy.whatCost
        default: SavingsCopy.letsDoIt
        }
    }
}
