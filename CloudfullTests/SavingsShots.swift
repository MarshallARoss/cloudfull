//
//  SavingsShots.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI
import UIKit
import Foundation
@testable import Cloudfull

/// What the savings pictures and layout tests share: the phones, the languages, the offers from the real price table
/// and the window that draws one screen to a PNG. Pictures are drawn only when `CLOUDFULL_SHOTS_DIR` is set (pass it
/// as `TEST_RUNNER_CLOUDFULL_SHOTS_DIR=<host folder>`).
@MainActor
enum SavingsShots {
    static var directory: URL? {
        guard let path = ProcessInfo.processInfo.environment["CLOUDFULL_SHOTS_DIR"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    struct Phone: Sendable {
        let width: CGFloat
        let height: CGFloat
        let safeTop: CGFloat
        let safeBottom: CGFloat
        var label: String { "\(Int(width))x\(Int(height))" }
        /// The height between the status bar and the home indicator.
        var safeHeight: CGFloat { height - safeTop - safeBottom }
    }

    static let designed = Phone(width: 402, height: 874, safeTop: 62, safeBottom: 34)
    static let mini = Phone(width: 375, height: 812, safeTop: 50, safeBottom: 34)
    static let largest = Phone(width: 440, height: 956, safeTop: 62, safeBottom: 34)
    static let se = Phone(width: 375, height: 667, safeTop: 20, safeBottom: 0)

    static let languages = ["en", "de", "es", "es-419", "fr", "it", "ja", "ko", "pt-BR", "zh-Hans", "zh-Hant"]

    /// The storefront whose prices a language's pictures show.
    static let storefronts = ["en": "USA", "de": "DEU", "es": "ESP", "es-419": "MEX", "fr": "FRA", "it": "ITA",
                              "ja": "JPN", "ko": "KOR", "pt-BR": "BRA", "zh-Hans": "CHN", "zh-Hant": "TWN"]
    static let locales = ["USA": "en_US", "DEU": "de_DE", "ESP": "es_ES", "MEX": "es_MX", "FRA": "fr_FR",
                          "ITA": "it_IT", "JPN": "ja_JP", "KOR": "ko_KR", "BRA": "pt_BR", "CHN": "zh_CN",
                          "TWN": "zh_TW", "GBR": "en_GB", "CHE": "de_CH", "IDN": "id_ID", "VNM": "vi_VN",
                          "TZA": "en_TZ", "COL": "es_CO", "CHL": "es_CL"]

    /// A library of each plan that the path is for, in iCloud GB.
    static let libraries: [(name: String, gigabytes: Double)] = [("2tb", 1_000), ("6tb", 4_000), ("12tb", 9_000)]

    static func words(_ language: String) -> SavingsCopy {
        let bundle = Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:))
        return SavingsCopy(bundle: bundle ?? .main, locale: Locale(identifier: language))
    }

    /// The offer of a library in a storefront, with the real Apple prices of the app's table. Our price is one month of
    /// Apple's plan, as the products are priced.
    static func offer(_ gigabytes: Double, storefront: String) -> SavingsOffer? {
        let table = ICloudPriceTable.shared
        let row = table.entry(forStorefront: storefront)
        let run = SavingsTest.run(gigabytes)
        let style = Decimal.FormatStyle.Currency(code: row.entry.currency,
                                                 locale: Locale(identifier: locales[storefront] ?? "en_US"))
        let decision = SavingsDecision.make(
            run: run, storefront: SavingsStorefrontRead(countryCode: storefront, productCurrency: row.entry.currency),
            table: table) { tier in
            guard let month = row.entry.monthly[tier] else { return nil }
            return SavingsProduct(id: StoreProducts.oneTimeID(forPlan: tier.analyticsName), price: month,
                                  displayPrice: month.formatted(style), priceFormatStyle: style)
        }
        guard case .show(let offer) = decision else { return nil }
        return offer
    }

    /// One savings screen as the flow shows it: the sky, then the screen, with no motion.
    static func screen(_ screen: OnboardingScreen, offer: SavingsOffer, words: SavingsCopy) -> some View {
        ZStack {
            SkyBackground(step: 0, drifts: false)
            SavingsPathScreen(screen: screen, offer: offer, isBusy: false, words: words, onButton: { _ in })
        }
        .environment(\.savingsMotion, false)
    }

    private static func scrollView(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView { return scroll }
        return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    /// Hosts `content` in a window of the phone's size and writes one PNG at scale 2.
    static func draw<V: View>(_ name: String, phone: Phone, height: CGFloat? = nil, textSize: DynamicTypeSize = .large,
                              settle: Duration = .milliseconds(250), pages: Bool = false,
                              @ViewBuilder _ content: () -> V) async {
        guard let directory else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let frame = CGRect(x: 0, y: 0, width: phone.width, height: height ?? phone.height)
        let root = content()
            .safeAreaPadding(.top, phone.safeTop)
            .safeAreaPadding(.bottom, phone.safeBottom)
            .ignoresSafeArea()
            .environment(\.dynamicTypeSize, textSize)
        let host = UIHostingController(rootView: root)
        // Only the drawn phone's safe area counts.
        host.safeAreaRegions = []
        host.traitOverrides.preferredContentSizeCategory = UIContentSizeCategory(textSize)
        host.traitOverrides.userInterfaceStyle = .light
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: frame)
        // A short phone is drawn lower down, clear of this simulator's own status bar.
        let room = (scene?.screen.bounds.height ?? frame.height) - frame.height
        window.frame = frame.offsetBy(dx: 0, dy: min(max(room, 0), 120))
        window.rootViewController = host
        window.isHidden = false
        window.layoutIfNeeded()
        try? await Task.sleep(for: settle)
        window.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        func write(_ file: String) {
            let image = UIGraphicsImageRenderer(bounds: CGRect(origin: .zero, size: frame.size), format: format).image { _ in
                window.drawHierarchy(in: CGRect(origin: .zero, size: frame.size), afterScreenUpdates: true)
            }
            if let data = image.pngData() {
                try? data.write(to: directory.appendingPathComponent(file))
            }
        }
        write(name)
        // The rest of a page that scrolls: one more picture for each screenful, as `-p2`, `-p3`.
        if pages, let scroll = scrollView(in: host.view) {
            let step = scroll.bounds.height - scroll.adjustedContentInset.top - scroll.adjustedContentInset.bottom
            let last = scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
            var offset = scroll.contentOffset.y
            var page = 2
            while step > 80, offset < last - 1, page <= 9 {
                offset = min(offset + step - 40, last)
                scroll.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
                window.layoutIfNeeded()
                try? await Task.sleep(for: .milliseconds(250))
                write(name.replacingOccurrences(of: ".png", with: "-p\(page).png"))
                page += 1
            }
        }
        window.isHidden = true
        window.rootViewController = nil
    }
}
