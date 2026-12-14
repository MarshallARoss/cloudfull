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
    private func shoot(_ state: String, entitlements: Entitlements, askToBuyPending: Bool = false, settle: UInt64 = 2_000_000_000) async {
        guard let directory = Self.shotsDirectory else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for size in Self.shotSizes {
            // The window is a scene window, which already has this simulator's own safe area. Drop it and
            // set the safe area of the size being drawn (a notch phone or a small phone), so the shot is true.
            let root = PaywallView(source: .keep, entitlements: entitlements, askToBuyPending: askToBuyPending)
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
}
