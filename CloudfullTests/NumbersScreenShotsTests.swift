//
//  NumbersScreenShotsTests.swift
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

/// Picture tests for the three screens of the numbers screen work (1.3.12): the numbers screen itself, the paywall
/// with the saving band, and the "Message me" sheet. They run ONLY when `CLOUDFULL_SHOTS_DIR` is set (pass it as
/// `TEST_RUNNER_CLOUDFULL_SHOTS_DIR=<host folder>`); without it each test returns at once. Every PNG name starts
/// with "numbers-".
///
/// Part of `EntitlementsStoreKitTests` (an extension), like `PaywallStateShotsTests`: the tests share its
/// `.serialized` trait, the one simulated StoreKit store and its `tearDown()`. A shot makes its own `Entitlements`
/// instance, never `Entitlements.shared`, and writes no user defaults. The one count a paywall shot can add is
/// `paywall.savingsBand.shown` (or `.droppedCompact`) in `Usage.shared`; other tests read counts as differences.
extension EntitlementsStoreKitTests {

    private static var numbersShotsDirectory: URL? {
        guard let path = ProcessInfo.processInfo.environment["CLOUDFULL_SHOTS_DIR"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    private struct NumbersPhone {
        let width: CGFloat
        let height: CGFloat
        let safeTop: CGFloat
        let safeBottom: CGFloat
        var label: String { "\(Int(width))x\(Int(height))" }
        var compact: Bool { OnboardingLayout.isCompact(containerHeight: height) }
    }

    private static let bigPhone = NumbersPhone(width: 402, height: 874, safeTop: 59, safeBottom: 34)
    private static let smallPhone = NumbersPhone(width: 375, height: 667, safeTop: 20, safeBottom: 0)

    /// Hosts `content` in a window of `frame` size and writes one PNG at scale 2. Light mode, Dynamic Type large.
    private func numbersDraw<V: View>(_ name: String, frame: CGRect, safeTop: CGFloat = 0, safeBottom: CGFloat = 0,
                                      settle: UInt64 = 1_500_000_000, @ViewBuilder _ content: () -> V) async {
        guard let directory = Self.numbersShotsDirectory else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // The window is a scene window with this simulator's own safe area. Drop it, then set the safe area of the
        // phone being drawn, as `PaywallStateShotsTests` does.
        let root = content()
            .safeAreaPadding(.top, safeTop)
            .safeAreaPadding(.bottom, safeBottom)
            .ignoresSafeArea()
            .environment(\.dynamicTypeSize, .large)
        let host = UIHostingController(rootView: root)
        host.traitOverrides.preferredContentSizeCategory = .large
        host.traitOverrides.userInterfaceStyle = .light
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: frame)
        window.frame = frame
        window.rootViewController = host
        window.isHidden = false
        window.layoutIfNeeded()
        try? await Task.sleep(nanoseconds: settle)
        window.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: frame, format: format).image { _ in
            window.drawHierarchy(in: frame, afterScreenUpdates: true)
        }
        if let data = image.pngData() {
            try? data.write(to: directory.appendingPathComponent(name))
        }
        window.isHidden = true
        window.rootViewController = nil
    }

    // MARK: - 1. The numbers screen

    /// An offer built the way the app builds it (`SavingsScreenTests.offer`): the bundled price table, then
    /// `SavingsMath.offer`. 87 GB with 44,801 photos and 3,412 videos is the sample `-cloudfull-savings=87` makes
    /// (`OnboardingFlowStore.liveSavingsEstimator`).
    private func numbersOffer(gigabytes: Double, storefront: String) throws -> SavingsOffer {
        let row = ICloudPriceTable.shared.entry(forStorefront: storefront)
        let estimate = LibraryEstimate(photos: 44_801, videos: 3_412, bytes: Int64(gigabytes * Double(ICloudTier.bytesPerGB)))
        return try SavingsMath.offer(estimate: estimate, prices: row.entry, pricesKey: row.key).get()
    }

    /// The real flow container (`OnboardingFlowView`: the sky and the screen, the compact rule from the height)
    /// showing the numbers screen.
    private func shootNumbersScreen(_ name: String, offer: SavingsOffer, years: Int, phone: NumbersPhone,
                                    locale: Locale? = nil) async {
        let frame = CGRect(x: 0, y: 0, width: phone.width, height: phone.height)
        await numbersDraw("numbers-screen-\(name)-\(phone.label).png", frame: frame,
                          safeTop: phone.safeTop, safeBottom: phone.safeBottom) {
            OnboardingFlowView(screen: .savings, isBusy: false, isCompact: phone.compact,
                               onButton: { _, _ in }, onSlideFinished: { _ in }, onWalkthrough: { _ in },
                               savingsOffer: offer, savingsYears: years, onSavingsYears: { _ in })
                .environment(\.locale, locale ?? .current)
        }
    }

    @Test("Shot: the numbers screen, US 87 GB 5 years, 1 year, a 2 TB library at 10 years, Germany, Japan")
    func shotNumbersScreen() async throws {
        defer { tearDown() }
        guard Self.numbersShotsDirectory != nil else { return }
        let us87 = try numbersOffer(gigabytes: 87, storefront: "USA")
        let us310 = try numbersOffer(gigabytes: 310, storefront: "USA")
        let de87 = try numbersOffer(gigabytes: 87, storefront: "DEU")
        let jp87 = try numbersOffer(gigabytes: 87, storefront: "JPN")
        for phone in [Self.bigPhone, Self.smallPhone] {
            await shootNumbersScreen("us-87gb-5y", offer: us87, years: 5, phone: phone)
            await shootNumbersScreen("us-87gb-1y", offer: us87, years: 1, phone: phone)
            await shootNumbersScreen("us-310gb-10y", offer: us310, years: 10, phone: phone)
        }
        await shootNumbersScreen("de-87gb-5y", offer: de87, years: 5, phone: Self.bigPhone, locale: Locale(identifier: "de"))
        await shootNumbersScreen("ja-87gb-5y", offer: jp87, years: 5, phone: Self.bigPhone, locale: Locale(identifier: "ja"))
    }

    // MARK: - 2. The paywall with the saving band

    @Test("Shot: the paywall with the numbers screen's saving band (onboardingEnd, $24 a year)")
    func shotNumbersPaywallBand() async {
        defer { tearDown() }
        guard Self.numbersShotsDirectory != nil else { return }
        let entitlements = Entitlements(source: FakeStoreFactsSource())
        await entitlements.refresh()
        // The state `OnboardingFlowStore` sets before it raises the paywall (`Entitlements.savingBand`, internal).
        // The source `.onboardingEnd` is one of the two that `PaywallView.savingBandText` accepts.
        entitlements.savingBand = "$24"
        for phone in [Self.bigPhone, Self.smallPhone] {
            let frame = CGRect(x: 0, y: 0, width: phone.width, height: phone.height)
            await numbersDraw("numbers-paywall-band-\(phone.label).png", frame: frame,
                              safeTop: phone.safeTop, safeBottom: phone.safeBottom, settle: 2_000_000_000) {
                PaywallView(source: .onboardingEnd, entitlements: entitlements)
            }
        }
    }

    // MARK: - 3. The "Message me" sheet

    /// The sheet's trial words as the paywall passes them: `PaywallView.monthlyButtonTitle` with a 7-day trial.
    private var numbersTrialTitle: String {
        PaywallView.monthlyButtonTitle(PaywallView.trialLine(value: 1, unit: .week, price: "$1"))
    }

    @Test("Shot: the Message me sheet, drawn alone and presented over the paywall")
    func shotNumbersMessageSheet() async {
        defer { tearDown() }
        guard Self.numbersShotsDirectory != nil else { return }
        let entitlements = Entitlements(source: FakeStoreFactsSource())
        await entitlements.refresh()
        let title = numbersTrialTitle
        // A. The content alone, 402 pt wide, on white. The app sizes the sheet to its content with
        // `.presentationDetents([.height(contentHeight)])`: the height is measured at run time (330 pt before the
        // first measure), so this window is a little taller than the content and the white shows below it.
        await numbersDraw("numbers-message-sheet-content-402x400.png", frame: CGRect(x: 0, y: 0, width: 402, height: 400),
                          settle: 1_500_000_000) {
            MessageMeSheet(entitlements: entitlements, trialTitle: title)
                .background(Color.white)
        }
        // B. The real sheet presentation over the dimmed paywall (the system draws the detent, the dim and the grabber).
        let phone = Self.bigPhone
        let frame = CGRect(x: 0, y: 0, width: phone.width, height: phone.height)
        await numbersDraw("numbers-message-sheet-over-paywall-\(phone.label).png", frame: frame,
                          safeTop: phone.safeTop, safeBottom: phone.safeBottom, settle: 3_000_000_000) {
            PaywallView(source: .keep, entitlements: entitlements)
                .sheet(isPresented: .constant(true)) {
                    MessageMeSheet(entitlements: entitlements, trialTitle: title)
                }
        }
    }
}
