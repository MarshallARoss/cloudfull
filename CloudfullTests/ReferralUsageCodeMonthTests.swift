//
//  ReferralUsageCodeMonthTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// `Usage.codeMonth(tier:owner:)`: the counts of a free month that an offer code started.
@Suite("ReferralUsageCodeMonthTests", .serialized)
@MainActor
struct ReferralUsageCodeMonthTests {
    private static let expected = [
        "purchase.viaOfferCode": 1,
        "purchase.monthly.success": 1,
        "purchase.monthly.100b.success": 1,
        "purchaseElsewhere.monthly.noToken": 1,
    ]

    private func throwawayDefaults() -> UserDefaults {
        let name = "ReferralUsageCodeMonthTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test("A code month writes the four offer code keys and nothing else")
    func writesOnlyTheOfferCodeKeys() {
        let usage = Usage(defaults: throwawayDefaults())
        usage.beginSession(cold: false)
        let before = usage.current.counts
        let factsBefore = usage.current.facts
        usage.codeMonth(tier: "100b", owner: "noToken")
        var added = usage.current.counts
        for (key, n) in before { added[key, default: 0] -= n }
        #expect(added.filter { $0.value != 0 } == Self.expected)
        // No trial start, no hard outcome, no source, no "paid": nothing was bought.
        #expect(usage.current.facts == factsBefore)
    }

    @Test("A code month that arrives while no session is open is counted in the next one")
    func keptWhileTheSessionIsSealed() {
        let usage = Usage(defaults: throwawayDefaults())
        usage.beginSession(cold: false)
        usage.endSession(by: "test")
        usage.codeMonth(tier: "100b", owner: "noToken")
        usage.beginSession(cold: false)
        for (key, n) in Self.expected { #expect(usage.current.counts[key] == n, "\(key)") }
    }
}
