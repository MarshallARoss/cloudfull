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

/// Picture tests for the three screens of the numbers screen work: the numbers screen itself (`NumbersScreenShotsTests`),
/// and the paywall with the saving band and the "Message me" sheet (in `EntitlementsStoreKitTests`). They run ONLY when `CLOUDFULL_SHOTS_DIR` is set (pass it as
/// `TEST_RUNNER_CLOUDFULL_SHOTS_DIR=<host folder>`); without it each test returns at once. Every PNG name starts
/// with "numbers-".
///
/// The last two are part of `EntitlementsStoreKitTests` (an extension), like `PaywallStateShotsTests`: they share its
/// `.serialized` trait, the one simulated StoreKit store and its `tearDown()`. A shot makes its own `Entitlements`
/// instance, never `Entitlements.shared`, and writes no user defaults. The one count a paywall shot can add is
/// `paywall.savingsBand.shown` (or `.droppedCompact`) in `Usage.shared`; other tests read counts as differences.
/// What the picture tests share.
@MainActor
private enum NumbersShots {
    static var directory: URL? {
        guard let path = ProcessInfo.processInfo.environment["CLOUDFULL_SHOTS_DIR"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    struct Phone {
        let width: CGFloat
        let height: CGFloat
        let safeTop: CGFloat
        let safeBottom: CGFloat
        var label: String { "\(Int(width))x\(Int(height))" }
        var compact: Bool { OnboardingLayout.isCompact(containerHeight: height) }
    }

    static let bigPhone = Phone(width: 402, height: 874, safeTop: 62, safeBottom: 34)
    static let smallPhone = Phone(width: 375, height: 667, safeTop: 20, safeBottom: 0)

    /// Hosts `content` in a window of `frame` size and writes one PNG at scale 2. Light mode, Dynamic Type large.
    static func draw<V: View>(_ name: String, frame: CGRect, safeTop: CGFloat = 0, safeBottom: CGFloat = 0,
                                      settle: UInt64 = 1_500_000_000,
                                  textSize: DynamicTypeSize = .large,
                                  @ViewBuilder _ content: () -> V) async {
        guard let directory = directory else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // The window is a scene window with this simulator's own safe area. Drop it, then set the safe area of the
        // phone being drawn, as `PaywallStateShotsTests` does.
        let root = content()
            .safeAreaPadding(.top, safeTop)
            .safeAreaPadding(.bottom, safeBottom)
            .ignoresSafeArea()
            .environment(\.dynamicTypeSize, textSize)
        let host = UIHostingController(rootView: root)
        // Only the drawn phone's safe area counts: the simulator's own would blur the top of a short phone.
        host.safeAreaRegions = []
        host.traitOverrides.preferredContentSizeCategory = UIContentSizeCategory(textSize)
        host.traitOverrides.userInterfaceStyle = .light
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: frame)
        // A short phone is drawn lower down, clear of this simulator's own status bar area (it would blur its top).
        let room = (scene?.screen.bounds.height ?? frame.height) - frame.height
        window.frame = frame.offsetBy(dx: 0, dy: min(max(room, 0), 120))
        window.rootViewController = host
        window.isHidden = false
        window.layoutIfNeeded()
        try? await Task.sleep(nanoseconds: settle)
        window.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: CGRect(origin: .zero, size: frame.size), format: format).image { _ in
            window.drawHierarchy(in: CGRect(origin: .zero, size: frame.size), afterScreenUpdates: true)
        }
        if let data = image.pngData() {
            try? data.write(to: directory.appendingPathComponent(name))
        }
        window.isHidden = true
        window.rootViewController = nil
    }
}

// MARK: - 1. The numbers screen

/// The language of the pictures is the language of the run: `String(localized:)` reads the app's bundle. For another
/// language, set `AppleLanguages` and `AppleLocale` in the simulator app's defaults and run again. Every number here is an
/// invented sample.
@Suite("NumbersScreenShotsTests", .serialized)
@MainActor
struct NumbersScreenShotsTests {
    private var language: String { Bundle.main.preferredLocalizations.first ?? "en" }

    /// A 200 GB plan with 155 GB to delete: $36 a year, $12 after.
    private static let sample = SavingsOffer(
        libraryGB: 190, photos: 12_000, videos: 900, fits: .gb200, smaller: .gb50, deleteGB: 155,
        currency: "USD", digits: 0, pricesKey: "USA", yearlyCost: 36, yearlySaving: 24)
    /// A 6 TB plan down to 2 TB: $360 a year, $120 after.
    private static let large = SavingsOffer(
        libraryGB: 2_390, photos: 90_000, videos: 9_000, fits: .tb6, smaller: .tb2, deleteGB: 350,
        currency: "USD", digits: 0, pricesKey: "USA", yearlyCost: 360, yearlySaving: 240)

    private func offer(gigabytes: Double, storefront: String) throws -> SavingsOffer {
        let row = ICloudPriceTable.shared.entry(forStorefront: storefront)
        let estimate = LibraryEstimate(photos: 12_000, videos: 900, bytes: Int64(gigabytes * Double(ICloudTier.bytesPerGB)))
        return try SavingsMath.offer(estimate: estimate, prices: row.entry, pricesKey: row.key).get()
    }

    /// The real flow container (the sky, the screen, the pinned button; the compact rule from the height).
    private func shoot(_ name: String, offer: SavingsOffer, years: Int, phone: NumbersShots.Phone,
                       textSize: DynamicTypeSize = .large) async {
        let frame = CGRect(x: 0, y: 0, width: phone.width, height: phone.height)
        await NumbersShots.draw("numbers-screen-\(language)-\(name)-\(phone.label).png", frame: frame,
                                safeTop: phone.safeTop, safeBottom: phone.safeBottom, textSize: textSize) {
            OnboardingFlowView(screen: .savings, isBusy: false, isCompact: phone.compact,
                               onButton: { _, _ in }, onSlideFinished: { _ in }, onWalkthrough: { _ in },
                               savingsOffer: offer, savingsYears: years, onSavingsYears: { _ in })
        }
    }

    @Test("Shot: the numbers screen in the run's language")
    func shotNumbersScreen() async throws {
        guard NumbersShots.directory != nil else { return }
        let big = NumbersShots.bigPhone, small = NumbersShots.smallPhone
        switch language {
        case "en":
            for years in [1, 5, 10] { await shoot("\(years)y", offer: Self.sample, years: years, phone: big) }
            await shoot("6tb-5y", offer: Self.large, years: 5, phone: big)
            await shoot("5y", offer: Self.sample, years: 5, phone: small)
            await shoot("6tb-10y", offer: Self.large, years: 10, phone: small)
            await shoot("5y", offer: Self.sample, years: 5,
                        phone: NumbersShots.Phone(width: 440, height: 956, safeTop: 62, safeBottom: 34))
            for storefront in ["IDN", "KOR", "COL"] {
                let long = try offer(gigabytes: 11_990, storefront: storefront)
                await shoot("\(storefront)-10y", offer: long, years: 10, phone: big)
                await shoot("\(storefront)-10y", offer: long, years: 10, phone: small)
            }
            await shoot("ax1-5y", offer: Self.sample, years: 5, phone: big, textSize: .accessibility1)
            await shoot("ax5-5y", offer: Self.sample, years: 5, phone: small, textSize: .accessibility5)
        default:
            let storefront = ["de": "DEU", "fr": "FRA", "pt-BR": "BRA", "ja": "JPN", "es": "ESP", "it": "ITA",
                              "ko": "KOR"][language] ?? "USA"
            let local = try offer(gigabytes: 190, storefront: storefront)
            await shoot("5y", offer: local, years: 5, phone: big)
            await shoot("5y", offer: local, years: 5, phone: small)
        }
    }
}

// MARK: - 2 and 3. The paywall band and the "Message me" sheet

extension EntitlementsStoreKitTests {

    // MARK: - 2. The paywall with the saving band

    @Test("Shot: the paywall with the numbers screen's saving band (onboardingEnd, $24 a year)")
    func shotNumbersPaywallBand() async {
        defer { tearDown() }
        guard NumbersShots.directory != nil else { return }
        let entitlements = Entitlements(source: FakeStoreFactsSource())
        await entitlements.refresh()
        // The state `OnboardingFlowStore` sets before it raises the paywall (`Entitlements.savingBand`, internal).
        // The source `.onboardingEnd` is one of the two that `PaywallView.savingBandText` accepts.
        entitlements.savingBand = "$24"
        for phone in [NumbersShots.bigPhone, NumbersShots.smallPhone] {
            let frame = CGRect(x: 0, y: 0, width: phone.width, height: phone.height)
            await NumbersShots.draw("numbers-paywall-band-\(phone.label).png", frame: frame,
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
        guard NumbersShots.directory != nil else { return }
        let entitlements = Entitlements(source: FakeStoreFactsSource())
        await entitlements.refresh()
        let title = numbersTrialTitle
        // A. The content alone, 402 pt wide, on white. The app sizes the sheet to its content with
        // `.presentationDetents([.height(contentHeight)])`: the height is measured at run time (330 pt before the
        // first measure), so this window is a little taller than the content and the white shows below it.
        await NumbersShots.draw("numbers-message-sheet-content-402x400.png", frame: CGRect(x: 0, y: 0, width: 402, height: 400),
                          settle: 1_500_000_000) {
            MessageMeSheet(entitlements: entitlements, trialTitle: title)
                .background(Color.white)
        }
        // B. The real sheet presentation over the dimmed paywall (the system draws the detent, the dim and the grabber).
        let phone = NumbersShots.bigPhone
        let frame = CGRect(x: 0, y: 0, width: phone.width, height: phone.height)
        await NumbersShots.draw("numbers-message-sheet-over-paywall-\(phone.label).png", frame: frame,
                          safeTop: phone.safeTop, safeBottom: phone.safeBottom, settle: 3_000_000_000) {
            PaywallView(source: .keep, entitlements: entitlements)
                .sheet(isPresented: .constant(true)) {
                    MessageMeSheet(entitlements: entitlements, trialTitle: title)
                }
        }
    }
}
