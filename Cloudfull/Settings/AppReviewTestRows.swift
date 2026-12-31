//
//  AppReviewTestRows.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// Test rows for App Review and TestFlight (1.3.15). A tester has a small library, so they can never reach the 6 TB and
/// 12 TB prices or see both versions of the savings screens. These rows exist ONLY in a sandbox install
/// (`Entitlements.isSandbox`); an App Store install never has them and ignores anything they saved. English only.
///
/// Nothing here goes to the ad networks (they take production installs only) or into the counts of the two versions.
struct AppReviewTestRows: View {
    @ObservedObject var entitlements: Entitlements

    @State private var run: Run?
    /// The screens were played to their end: the price follows once the cover is gone.
    @State private var priceIsNext = false

    /// One play of the screens.
    struct Run: Identifiable {
        let id = UUID()
        let offer: SavingsOffer
        let variant: SavingsVariant
    }

    var body: some View {
        Picker(selection: Binding(get: { entitlements.testPlanChoice }, set: { entitlements.setTestPlan($0) })) {
            Text(verbatim: "Off").tag(ICloudTier?.none)
            Text(verbatim: "2 TB").tag(ICloudTier?.some(.tb2))
            Text(verbatim: "6 TB").tag(ICloudTier?.some(.tb6))
            Text(verbatim: "12 TB").tag(ICloudTier?.some(.tb12))
        } label: {
            Text(verbatim: "Test: iCloud plan")
        }
        .accessibilityIdentifier("settings_test_plan")

        Picker(selection: Binding(get: { entitlements.testVariantChoice }, set: { entitlements.setTestVariant($0) })) {
            Text(verbatim: "Automatic").tag(SavingsVariant?.none)
            Text(verbatim: "Chat").tag(SavingsVariant?.some(.chat))
            Text(verbatim: "Pile").tag(SavingsVariant?.some(.pile))
        } label: {
            Text(verbatim: "Test: savings screens")
        }
        .accessibilityIdentifier("settings_test_variant")

        Button {
            if let offer = entitlements.testOffer() {
                run = Run(offer: offer, variant: entitlements.testVariant)
            } else {
                // No product or no price row for this plan: the price screen says what it can.
                entitlements.raiseSettingsPrice()
            }
        } label: {
            Text(verbatim: "Show savings screens")
        }
        .accessibilityIdentifier("settings_test_show")
        .fullScreenCover(item: $run, onDismiss: {
            guard priceIsNext else { return }
            priceIsNext = false
            entitlements.raiseSettingsPrice()
        }) { run in
            TestSavingsScreens(run: run, onClose: { self.run = nil }) {
                entitlements.testScreensPlayed(run.offer.fits)
                priceIsNext = true
                self.run = nil
            }
        }
    }
}

/// The screens of one version, from the first one, as the onboarding shows them. Nothing is counted or saved.
private struct TestSavingsScreens: View {
    let run: AppReviewTestRows.Run
    /// Leaves without the price. A full-screen cover has no swipe.
    let onClose: () -> Void
    let onDone: () -> Void

    @State private var screen: OnboardingScreen = .savingsPay
    @State private var isTransitioning = false

    var body: some View {
        GeometryReader { geo in
            OnboardingFlowView(screen: screen, isBusy: false, isTransitioning: isTransitioning,
                               isCompact: OnboardingLayout.isCompact(containerHeight: geo.size.height),
                               onButton: { _, from in advance(from) },
                               onSlideFinished: { _ in isTransitioning = false },
                               onWalkthrough: { _ in },
                               savingsOffer: run.offer)
        }
        .overlay(alignment: .topTrailing) {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(OnboardingStyle.navy)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .padding(.trailing, 8)
            .accessibilityLabel(Text(verbatim: "Close"))
            .accessibilityIdentifier("settings_test_close")
        }
        // A slide may never report its end (Reduce Motion): the buttons work again after the flow's own wait.
        .task(id: screen) {
            try? await Task.sleep(for: .milliseconds(800))
            if !Task.isCancelled { isTransitioning = false }
        }
        .preferredColorScheme(.light)
    }

    private func advance(_ from: OnboardingScreen) {
        guard from == screen, !isTransitioning else { return }
        guard let next = OnboardingScreen.afterSavings(from, variant: run.variant) else {
            onDone()
            return
        }
        isTransitioning = true
        screen = next
    }
}
