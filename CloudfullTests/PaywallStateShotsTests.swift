//
//  PaywallStateShotsTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import StoreKit
import StoreKitTest
import SwiftUI
import UIKit
import Foundation
@testable import Cloudfull

/// Picture tests: draw the real `PaywallView` in every state to PNG files, so a person can look at
/// the rare states in the new look. They run ONLY when `CLOUDFULL_SHOTS_DIR` is set (pass it as
/// `TEST_RUNNER_CLOUDFULL_SHOTS_DIR=<host folder>`); without it each test returns at once.
///
/// Part of `EntitlementsStoreKitTests` (an extension), so they share its `.serialized` trait, the one
/// simulated StoreKit store, and its `tearDown()`. A shot uses its own `Entitlements` instance, never
/// `Entitlements.shared`, and no paywall request, so it leaves no products, defaults or facts behind.
/// The one count it can add is `paywall.cardsNotReady` in `Usage.shared` (the loading state); other
/// tests read counts as before/after differences.
extension EntitlementsStoreKitTests {

    private static var shotsDirectory: URL? {
        guard let path = ProcessInfo.processInfo.environment["CLOUDFULL_SHOTS_DIR"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    private struct ShotSize {
        let width: CGFloat
        let height: CGFloat
        let label: String
        let accessibility: Bool
        let safeTop: CGFloat
        let safeBottom: CGFloat
    }

    private static let shotSizes = [
        ShotSize(width: 402, height: 874, label: "default", accessibility: false, safeTop: 59, safeBottom: 34),
        ShotSize(width: 375, height: 667, label: "default", accessibility: false, safeTop: 20, safeBottom: 0),
        ShotSize(width: 402, height: 874, label: "accessibility1", accessibility: true, safeTop: 59, safeBottom: 34)
    ]

    /// Hosts the real paywall in a window of each size and writes one PNG per size.
    private func shoot(_ state: String, entitlements: Entitlements, askToBuyPending: Bool = false, settle: UInt64 = 2_000_000_000,
                       source: Entitlements.PaywallSource = .keep) async {
        guard let directory = Self.shotsDirectory else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for size in Self.shotSizes {
            // The window is a scene window, which already has this simulator's own safe area. Drop it and
            // set the safe area of the size being drawn (a notch phone or a small phone), so the shot is true.
            let root = PaywallView(source: source, entitlements: entitlements, askToBuyPending: askToBuyPending)
                .safeAreaPadding(.top, size.safeTop)
                .safeAreaPadding(.bottom, size.safeBottom)
                .ignoresSafeArea()
                .environment(\.dynamicTypeSize, size.accessibility ? .accessibility1 : .large)
            let host = UIHostingController(rootView: root)
            host.traitOverrides.preferredContentSizeCategory = size.accessibility ? .accessibilityMedium : .large
            host.traitOverrides.userInterfaceStyle = .light
            let frame = CGRect(x: 0, y: 0, width: size.width, height: size.height)
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: frame)
            window.frame = frame
            window.rootViewController = host
            window.isHidden = false
            window.layoutIfNeeded()
            // The reveal animation and the plan cards' own load need a moment of run loop time.
            try? await Task.sleep(nanoseconds: settle)
            window.layoutIfNeeded()
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            let image = UIGraphicsImageRenderer(bounds: frame, format: format).image { _ in
                window.drawHierarchy(in: frame, afterScreenUpdates: true)
            }
            let name = "paywall-\(state)-\(Int(size.width))x\(Int(size.height))-\(size.label).png"
            if let data = image.pngData() {
                try? data.write(to: directory.appendingPathComponent(name))
            }
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    @Test("Shot: normal, both plans loaded")
    func shotNormal() async {
        defer { tearDown() }
        guard Self.shotsDirectory != nil else { return }
        let entitlements = Entitlements(source: FakeStoreFactsSource())
        await entitlements.refresh()
        await shoot("normal", entitlements: entitlements)
    }

    @Test("Shot: the price screen the savings path raised, with the band")
    func shotBand() async {
        defer { tearDown() }
        guard Self.shotsDirectory != nil else { return }
        let entitlements = Entitlements(source: FakeStoreFactsSource())
        await entitlements.refresh()
        entitlements.savingBand = SavingsPathBand(amount: "$84", currency: "USD")
        // The path raises the price from an onboarding source; `.keep` would take the later band.
        await shoot("band", entitlements: entitlements, source: .onboardingEnd)
    }

    @Test("Shot: only the monthly product loaded, so the card says the App Store did not answer")
    func shotMonthlyOnly() async {
        defer { tearDown() }
        guard Self.shotsDirectory != nil else { return }
        let fake = FakeStoreFactsSource()
        fake.productsOverride = { try await LiveStoreFactsSource().products().filter { StoreProducts.isMonthly($0.id) } }
        let entitlements = Entitlements(source: fake)
        await entitlements.refresh()
        await shoot("monthlyOnly", entitlements: entitlements, settle: 6_000_000_000)
    }

    @Test("Shot: loading, no plans yet and no failure")
    func shotLoading() async {
        defer { tearDown() }
        guard Self.shotsDirectory != nil else { return }
        let entitlements = Entitlements(source: FakeStoreFactsSource())   // never refreshed
        // Short settle: the plan cards are still on their own `ProductView(id:)` load (placeholder price).
        await shoot("loading", entitlements: entitlements, settle: 400_000_000)
    }

    @Test("Shot: the plans failed to load")
    func shotProductsFailed() async {
        defer { tearDown() }
        guard Self.shotsDirectory != nil else { return }
        let fake = FakeStoreFactsSource()
        fake.productsOverride = { [] }
        let entitlements = Entitlements(source: fake)
        await entitlements.refresh()
        await shoot("productsFailed", entitlements: entitlements)
    }

    @Test("Shot: payments are not allowed")
    func shotPaymentsOff() async {
        defer { tearDown() }
        guard Self.shotsDirectory != nil else { return }
        let fake = FakeStoreFactsSource()
        fake.canMakePaymentsOverride = false
        let entitlements = Entitlements(source: fake)
        await entitlements.refresh()
        await shoot("paymentsOff", entitlements: entitlements)
    }

    @Test("Shot: Ask to Buy is pending")
    func shotAskToBuyPending() async {
        defer { tearDown() }
        guard Self.shotsDirectory != nil else { return }
        let entitlements = Entitlements(source: FakeStoreFactsSource())
        await entitlements.refresh()
        await shoot("askToBuyPending", entitlements: entitlements, askToBuyPending: true)
    }

    @Test("Shot: the monthly subscription is in billing retry, so the banner shows")
    func shotPaymentIssue() async throws {
        defer { tearDown() }
        guard Self.shotsDirectory != nil else { return }
        let fake = FakeStoreFactsSource()
        let entitlements = Entitlements(source: fake)
        await entitlements.refresh()
        session.billingGracePeriodIsEnabled = false
        session.shouldEnterBillingRetryOnRenewal = true
        _ = try await session.buyProduct(identifier: StoreProducts.monthly)
        try session.forceRenewalOfSubscription(productIdentifier: StoreProducts.monthly)
        for _ in 0..<40 where entitlements.subscriptionStatus?.state != .inBillingRetryPeriod {
            await entitlements.refresh()
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        #expect(entitlements.subscriptionStatus?.state == .inBillingRetryPeriod)
        await shoot("paymentIssue", entitlements: entitlements)
    }

    // MARK: - Keep cloud pictures

    private func writePNG(_ image: UIImage?, named name: String) {
        guard let directory = Self.shotsDirectory, let data = image?.pngData() else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: directory.appendingPathComponent(name))
    }

    @Test("Shot: the Keep cloud, off and on, on dark and white, at several widths")
    func shotKeepCloudOutlines() {
        defer { tearDown() }
        guard Self.shotsDirectory != nil else { return }
        let backgrounds: [(name: String, color: Color, off: Color)] = [
            ("dark", Color(red: 0.08, green: 0.09, blue: 0.12), .white),
            ("white", .white, OnboardingStyle.navy)
        ]
        for background in backgrounds {
            for width in [18.0, 30, 60, 150] {
                let view = KeepCloudGlyph(isOn: false, width: width, offColor: background.off)
                    .padding(10)
                    .background(background.color)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 3
                writePNG(renderer.uiImage, named: "cloud-off-\(background.name)-\(Int(width)).png")
            }
            for width in [30.0, 150] {
                let view = KeepCloudGlyph(isOn: true, width: width, offColor: background.off)
                    .padding(10)
                    .background(background.color)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 3
                writePNG(renderer.uiImage, named: "cloud-on-\(background.name)-\(Int(width)).png")
            }
        }
    }

    @MainActor
    private final class FillProbeModel: ObservableObject {
        @Published var isOn = false
        @Published var token = 0
        @Published var bounce = 0
    }

    private struct FillProbe: View {
        @ObservedObject var model: FillProbeModel
        var body: some View {
            KeepCloudGlyph(isOn: model.isOn, width: 150, offColor: .white, bounceToken: model.bounce, animationToken: model.token)
                .padding(20)
                .background(Color(red: 0.08, green: 0.09, blue: 0.12))
        }
    }

    @Test("Shot: the Keep fill rises after a tap (frames at 0.1, 0.2 and 0.3 s)")
    func shotKeepFillFrames() async {
        defer { tearDown() }
        guard Self.shotsDirectory != nil else { return }
        let model = FillProbeModel()
        let host = UIHostingController(rootView: FillProbe(model: model))
        let frame = CGRect(x: 0, y: 0, width: 190, height: 160)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: frame)
        window.frame = frame
        window.rootViewController = host
        window.isHidden = false
        window.layoutIfNeeded()
        try? await Task.sleep(nanoseconds: 600_000_000)
        func frameImage() -> UIImage {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            return UIGraphicsImageRenderer(bounds: frame, format: format).image { _ in
                window.drawHierarchy(in: frame, afterScreenUpdates: true)
            }
        }
        writePNG(frameImage(), named: "cloud-fill-0.0.png")
        // The tap: the token and `isOn` change in the same update.
        model.token += 1
        model.isOn = true
        let start = Date()
        for mark in [0.1, 0.2, 0.3] {
            let wait = mark - Date().timeIntervalSince(start)
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            writePNG(frameImage(), named: "cloud-fill-\(mark).png")
        }
        try? await Task.sleep(nanoseconds: 800_000_000)
        writePNG(frameImage(), named: "cloud-fill-end.png")
        window.isHidden = true
        window.rootViewController = nil
    }

    // MARK: - Empty Bin button, ground truth

    @MainActor
    private func shootBinButton<V: View>(_ name: String, @ViewBuilder _ content: () -> V) async {
        guard Self.shotsDirectory != nil else { return }
        let root = content()
            .frame(width: 330)
            .padding(20)
            .background(Color(red: 0x1C / 255, green: 0x1C / 255, blue: 0x1E / 255))
            .frame(maxHeight: .infinity)
            .background(Color(red: 0x1C / 255, green: 0x1C / 255, blue: 0x1E / 255))
            .ignoresSafeArea()
            .preferredColorScheme(.dark)
        let host = UIHostingController(rootView: root)
        host.traitOverrides.userInterfaceStyle = .dark
        let frame = CGRect(x: 0, y: 0, width: 370, height: 110)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: frame)
        window.frame = frame
        window.rootViewController = host
        window.isHidden = false
        window.layoutIfNeeded()
        try? await Task.sleep(nanoseconds: 800_000_000)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        let image = UIGraphicsImageRenderer(bounds: frame, format: format).image { _ in
            window.drawHierarchy(in: frame, afterScreenUpdates: true)
        }
        writePNG(image, named: name)
        window.isHidden = true
        window.rootViewController = nil
    }

    @Test("Shot: the real Empty Bin button, enabled, disabled, and the walk-through copy")
    func shotBinButtons() async {
        defer { tearDown() }
        guard Self.shotsDirectory != nil else { return }
        // The real button, as in TrashView.emptyButton.
        await shootBinButton("bin-button-real-enabled.png") {
            Button(role: .destructive) {} label: {
                Text("Empty Bin").frame(maxWidth: .infinity)
            }
            .emptyBinButtonChrome()
        }
        await shootBinButton("bin-button-real-disabled.png") {
            Button(role: .destructive) {} label: {
                Text("Empty Bin").frame(maxWidth: .infinity)
            }
            .emptyBinButtonChrome()
            .disabled(true)
        }
        // The walk-through's copy (a904b4a): red label set by hand, no hit testing, inside a card that
        // sets the dark color scheme in its environment.
        await shootBinButton("bin-button-walkthrough.png") {
            Button(role: .destructive) {} label: {
                Text("Empty Bin")
                    .foregroundStyle(Color.red)
                    .frame(maxWidth: .infinity)
            }
            .emptyBinButtonChrome()
            .allowsHitTesting(false)
            .environment(\.colorScheme, .dark)
        }
    }

    @Test("Shot: the Keep fill alone, and fill with the bounce, at 0.1 and 0.2 s")
    func shotKeepFillAlongsideBounce() async {
        defer { tearDown() }
        guard Self.shotsDirectory != nil else { return }
        for withBounce in [false, true] {
            let model = FillProbeModel()
            let host = UIHostingController(rootView: FillProbe(model: model))
            let frame = CGRect(x: 0, y: 0, width: 190, height: 160)
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: frame)
            window.frame = frame
            window.rootViewController = host
            window.isHidden = false
            window.layoutIfNeeded()
            try? await Task.sleep(nanoseconds: 600_000_000)
            model.token += 1
            if withBounce { model.bounce += 1 }
            model.isOn = true
            let start = Date()
            for mark in [0.1, 0.2] {
                let wait = mark - Date().timeIntervalSince(start)
                if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
                let format = UIGraphicsImageRendererFormat()
                format.scale = 2
                let image = UIGraphicsImageRenderer(bounds: frame, format: format).image { _ in
                    window.drawHierarchy(in: frame, afterScreenUpdates: true)
                }
                writePNG(image, named: "cloud-\(withBounce ? "fillbounce" : "fillonly")-\(mark).png")
            }
            try? await Task.sleep(nanoseconds: 800_000_000)
            window.isHidden = true
            window.rootViewController = nil
        }
    }
}
