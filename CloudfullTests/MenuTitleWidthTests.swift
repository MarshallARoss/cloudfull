//
//  MenuTitleWidthTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import UIKit
@testable import Cloudfull

/// On iOS 27.0 (simulator) UIKit stops the app with "UICollectionView
/// dataSource is not set" when a filter menu opens with an unchecked row
/// that wraps to a second line. A 194 pt title wrapped and crashed; a
/// 176 pt title did not. Every menu title must stay on one line.
@Suite struct MenuTitleWidthTests {
    private static let keys = [
        "Random", "Newest first", "Oldest first",
        "Shrinkable", "Big (over 100 MB)", "Longer than a minute", "On this date",
        "Video", "Slo-mo", "Time-lapse", "Screen recording", "Cinematic",
        "Photo", "Live Photo", "Portrait", "Panorama", "Screenshot", "Favorites",
        "Recent", "Alphabetical", "Reset"
    ]

    @Test func everyMenuTitleFitsOnOneLine() throws {
        let languages = Bundle.main.localizations.filter { $0 != "Base" }
        #expect(languages.count >= 10)
        for language in languages {
            let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try #require(Bundle(path: path))
            for key in Self.keys {
                let title = bundle.localizedString(forKey: key, value: key, table: nil)
                let width = (title as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 17)]).width
                #expect(width <= 180, "\(language): \"\(title)\" is \(Int(width)) pt wide")
            }
        }
    }
}
