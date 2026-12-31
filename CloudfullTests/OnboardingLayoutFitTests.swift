//
//  OnboardingLayoutFitTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import SwiftUI
import UIKit
@testable import Cloudfull

/// "Nothing scrolls at the default text size" on a 402 x 874 pt phone and on
/// a 375 x 667 pt phone, proved by measuring each screen's content and its
/// pinned buttons with SwiftUI's own sizing. No second simulator is needed.
@Suite("OnboardingLayoutFitTests", .serialized)
@MainActor
struct OnboardingLayoutFitTests {

    private struct Phone {
        let name: String
        let width: CGFloat
        let height: CGFloat
        let safeTop: CGFloat
        let safeBottom: CGFloat
        let compact: Bool
    }

    private static let phones = [
        Phone(name: "402x874", width: 402, height: 874, safeTop: 62, safeBottom: 34, compact: false),
        Phone(name: "375x667", width: 375, height: 667, safeTop: 20, safeBottom: 0, compact: true),
    ]

    private func parts(_ screen: OnboardingScreen) -> (content: AnyView, buttons: AnyView) {
        let noop: (OnboardingButton) -> Void = { _ in }
        switch screen {
        case .welcome: return (AnyView(WelcomeScreen.content), AnyView(WelcomeScreen.buttons(isBusy: false, onButton: noop)))
        case .whatItDoes: return (AnyView(WhatItDoesScreen.content), AnyView(WhatItDoesScreen.buttons(isBusy: false, onButton: noop)))
        case .howItWorks: return (AnyView(HowItWorksScreen.content), AnyView(HowItWorksScreen.buttons(isBusy: false, onButton: noop)))
        case .allowAccess: return (AnyView(AllowAccessScreen.content), AnyView(AllowAccessScreen.buttons(isBusy: false, onButton: noop)))
        // The walk-through has its own scaled card layout, not the scaffold.
        case .walkthrough: return (AnyView(EmptyView()), AnyView(EmptyView()))
        case .notifications:
            return (AnyView(DailyCleanUpScreen.content(wheel: .constant(ReminderWheel()))),
                    AnyView(DailyCleanUpScreen.buttons(isBusy: false, wheel: ReminderWheel(), onButton: noop)))
        case .subscribe: return (AnyView(SubscribeOrTryScreen.content), AnyView(SubscribeOrTryScreen.buttons(isBusy: false, onButton: noop)))
        // The numbers screen (1.3.12): the picture's offer (US, 85 GB, 5 years). `SavingsScreenTests` covers the others.
        case .savings:
            return (AnyView(SavingsScreen.content(offer: Self.savingsOffer, years: 5, onYears: { _ in })),
                    AnyView(SavingsScreen.buttons(isBusy: false, onButton: noop)))
        }
    }

    /// US prices, a library of 87 GB (shown 85 GB): fits 200 GB, delete 40 GB, save $24 a year.
    private static let savingsOffer = SavingsOffer(
        libraryGB: 85, photos: 44_801, videos: 3_412, fits: .gb200, smaller: .gb50, deleteGB: 40,
        currency: "USD", digits: 0, pricesKey: "USA", yearlyCost: 36, yearlySaving: 24)

    private func height(of view: AnyView, width: CGFloat, compact: Bool) -> CGFloat {
        let host = UIHostingController(
            rootView: VStack(spacing: 0) { view }
                .environment(\.onboardingCompact, compact)
                .frame(width: width))
        return host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
    }

    @Test("Compact rule: a pure function of the full container height")
    func compactRule() {
        #expect(OnboardingLayout.isCompact(containerHeight: 874) == false)
        #expect(OnboardingLayout.isCompact(containerHeight: 844) == false)
        #expect(OnboardingLayout.isCompact(containerHeight: 667) == true)
    }

    @Test("Every screen fits above its pinned buttons at the default text size")
    func contentFits() {
        for phone in Self.phones {
            let column = min(OnboardingStyle.maxColumnWidth, phone.width) - 2 * OnboardingStyle.columnInset
            for screen in OnboardingScreen.allCases where screen != .walkthrough {
                let (content, buttons) = parts(screen)
                let contentHeight = height(of: content, width: column, compact: phone.compact)
                let buttonsHeight = height(of: buttons, width: column, compact: phone.compact)
                // Buttons block: its own bottom padding 16, plus the content's bottom padding 16.
                let usable = phone.height - phone.safeTop - phone.safeBottom - buttonsHeight - 16
                // The scaffold measures the scroll view from before the bottom
                // inset, so its hero padding can use a height that still
                // includes the buttons. Use that larger height here: a
                // conservative (larger) top, so a pass is a real pass.
                let measured = usable + buttonsHeight + 16
                let top: CGFloat = {
                    switch screen {
                    case .welcome, .whatItDoes: return max(16, 0.20 * measured)
                    default: return 24
                    }
                }()
                let free = usable - 16 - top - contentHeight
                #expect(contentHeight > 0 && buttonsHeight > 0, "\(screen) \(phone.name): measured nothing")
                #expect(free >= 0,
                        "\(screen) on \(phone.name) scrolls: content \(contentHeight) + top \(top) + 16 > usable \(usable); short by \(-free)")
            }
        }
    }

    @Test("Screen 5 fits in every language, with the buttons hidden and shown")
    func screenFiveFitsInEveryLanguage() throws {
        let noop: (OnboardingButton) -> Void = { _ in }
        var moved = ReminderWheel()
        moved.move(counted: {})
        for language in ["en", "de", "es", "es-419", "fr", "it", "ja", "ko", "pt-BR", "zh-Hans", "zh-Hant"] {
            let locale = Locale(identifier: language)
            var bundle = Bundle.main
            if language != "en" {
                let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"), "no \(language).lproj")
                bundle = try #require(Bundle(path: path))
            }
            let words = DailyCleanUpScreen.Words(bundle: bundle, locale: locale)
            for phone in Self.phones {
                let column = min(OnboardingStyle.maxColumnWidth, phone.width) - 2 * OnboardingStyle.columnInset
                // The notification drawing reads its words from the locale of the environment.
                let content = AnyView(DailyCleanUpScreen.content(wheel: .constant(ReminderWheel()), words: words)
                    .environment(\.locale, locale))
                let contentHeight = height(of: content, width: column, compact: phone.compact)
                let hidden = height(of: AnyView(DailyCleanUpScreen.buttons(isBusy: false, wheel: ReminderWheel(), words: words,
                                                                           onButton: noop)),
                                    width: column, compact: phone.compact)
                let shown = height(of: AnyView(DailyCleanUpScreen.buttons(isBusy: false, wheel: moved, words: words,
                                                                          onButton: noop)),
                                   width: column, compact: phone.compact)
                #expect(hidden == shown, "\(language) \(phone.name): the screen moves when the buttons come")
                // The same sum as `contentFits`: the buttons with their 16, the content's 16 and the top padding of 24.
                let free = phone.height - phone.safeTop - phone.safeBottom - shown - 16 - 16 - 24 - contentHeight
                #expect(contentHeight > 0 && shown > 0, "\(language) \(phone.name): measured nothing")
                #expect(free >= 0, "\(language) on \(phone.name) scrolls: short by \(-free)")
            }
        }
    }

    /// The folder for the review PNGs. Unset on a normal run and on the gate:
    /// then nothing is written. Set it with `TEST_RUNNER_ONBOARDING_SHOTS_DIR`
    /// (the same variable the UI test reads).
    private static var shotsDirectory: URL? {
        guard let path = ProcessInfo.processInfo.environment["ONBOARDING_SHOTS_DIR"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    private func render<V: View>(_ view: V, phone: Phone, to url: URL) {
        let root = ZStack {
            SkyBackground(step: 0, drifts: false)
            view
        }
        .environment(\.onboardingCompact, phone.compact)
        .safeAreaPadding(.top, phone.safeTop)
        .frame(width: phone.width, height: phone.height)
        let host = UIHostingController(rootView: root)
        host.safeAreaRegions = []
        host.view.frame = CGRect(x: 0, y: 0, width: phone.width, height: phone.height)
        // A window that is shown but never key: the app's real window keeps focus.
        let window = UIWindow(frame: host.view.frame)
        window.rootViewController = host
        window.isHidden = false
        host.view.layoutIfNeeded()
        let renderer = UIGraphicsImageRenderer(size: host.view.bounds.size)
        let image = renderer.image { _ in host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true) }
        window.isHidden = true
        do { try image.pngData()?.write(to: url) } catch {
            Issue.record("cannot write \(url.path): \(error)")
        }
    }

    @Test("Review PNGs: the six screens at 375 x 667 and the two photo gates; only when ONBOARDING_SHOTS_DIR is set")
    func writeReviewShots() throws {
        guard let base = Self.shotsDirectory else { return }
        let dir = base.appendingPathComponent("compact", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let compactPhone = Self.phones[1]
        for screen in OnboardingScreen.allCases where screen != .walkthrough {
            render(screenView(screen), phone: compactPhone,
                   to: dir.appendingPathComponent("\(screen.order + 1)-\(screen.rawValue)-375x667.png"))
        }
        // The two photo gates in the sky look, built from the same words
        // (`GateCopy`) and steps (`LimitedGateSteps`) as `PermissionGateView`.
        // These are unit-test renders, not screenshots of the running app:
        // no status bar, no app window.
        let phone = Self.phones[0]
        render(SkyGateScreen(title: GateCopy.limitedTitle, message: GateCopy.limitedMessage,
                             buttonTitle: "Open Settings", buttonIdentifier: "permission_limited_settings",
                             footnote: GateCopy.limitedFootnote, action: {}) {
            LimitedGateSteps()
        }, phone: phone, to: base.appendingPathComponent("9-limited-gate-render.png"))
        render(SkyGateScreen(title: GateCopy.deniedTitle, message: GateCopy.deniedMessage,
                             buttonTitle: "Open Settings", buttonIdentifier: "permission_denied_settings",
                             footnote: GateCopy.deniedFootnote, action: {}) {
            LimitedGateSteps(identifier: "permission_denied_steps")
        }, phone: phone, to: base.appendingPathComponent("10-denied-gate-render.png"))
    }

    @ViewBuilder
    private func screenView(_ screen: OnboardingScreen) -> some View {
        let noop: (OnboardingButton) -> Void = { _ in }
        switch screen {
        case .welcome: WelcomeScreen(isBusy: false, onButton: noop)
        case .whatItDoes: WhatItDoesScreen(isBusy: false, onButton: noop)
        case .howItWorks: HowItWorksScreen(isBusy: false, onButton: noop)
        case .allowAccess: AllowAccessScreen(isBusy: false, onButton: noop)
        case .walkthrough: EmptyView()
        case .notifications: DailyCleanUpScreen(isBusy: false, onButton: noop)
        case .subscribe: SubscribeOrTryScreen(isBusy: false, onButton: noop)
        case .savings: SavingsScreen(offer: Self.savingsOffer, years: 5, isBusy: false, onYears: { _ in }, onButton: noop)
        }
    }
}
