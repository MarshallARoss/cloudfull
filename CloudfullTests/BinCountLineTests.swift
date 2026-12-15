//
//  BinCountLineTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

@Suite("BinCountLineTests")
struct BinCountLineTests {

    @Test("Estimated size has the About prefix")
    func estimated() {
        let text = BinCountLine.text(videoCount: 2, photoCount: 0, bytes: 1_100_000_000, estimated: true)
        #expect(text.hasPrefix("2 videos \u{00B7} About "))
        #expect(text == "2 videos \u{00B7} About \(Fmt.bytes(1_100_000_000))")
    }

    @Test("One video is singular and a real size has no prefix")
    func singular() {
        let text = BinCountLine.text(videoCount: 1, photoCount: 0, bytes: 5_000_000, estimated: false)
        #expect(text == "1 video \u{00B7} \(Fmt.bytes(5_000_000))")
    }

    @Test("Videos and photos appear together")
    func both() {
        let text = BinCountLine.text(videoCount: 3, photoCount: 1, bytes: 9_000_000, estimated: false)
        #expect(text == "3 videos \u{00B7} 1 photo \u{00B7} \(Fmt.bytes(9_000_000))")
    }
}
