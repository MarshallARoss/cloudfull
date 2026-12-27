//
//  MessageSheetStoreKitTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import StoreKit
import StoreKitTest
import Foundation
@testable import Cloudfull

/// The purchase side of the "Message me" sheet (1.3.12), driven through a real `Entitlements` and the simulated
/// StoreKit store. No real purchase: a cancel result is fed to `handlePurchase`.
///
/// Part of `EntitlementsStoreKitTests` (an extension), so the tests share its `.serialized` trait and the one store.
extension EntitlementsStoreKitTests {

    private func sheetCount(_ key: String) -> Int { Usage.shared.current.counts[key] ?? 0 }

    @Test("A start from the sheet counts purchase.monthly.started once and startFrom.<source> once")
    func sheetStartCountsOnce() async {
        defer { tearDown() }
        let entitlements = Entitlements(source: FakeStoreFactsSource())
        await entitlements.refresh()
        Usage.shared.beginSession(cold: false)
        guard let monthly = entitlements.products.first(where: { $0.id == entitlements.offeredMonthlyID }) else {
            Issue.record("Monthly product did not load")
            return
        }
        let started = sheetCount("purchase.monthly.started")
        let startFrom = sheetCount("purchase.monthly.startFrom.onboardingEnd")
        entitlements.presentOnboardingPaywall()
        entitlements.purchaseStarted(monthly, fromMessageSheet: true)
        #expect(sheetCount("purchase.monthly.started") - started == 1)
        #expect(sheetCount("purchase.monthly.startFrom.onboardingEnd") - startFrom == 1)
        entitlements.clearPaywall()
    }

    @Test("A cancel of Apple's sheet that the sheet started counts cancelled.fromMessageSheet once; a price-screen cancel does not")
    func sheetCancelKeys() async {
        defer { tearDown() }
        let entitlements = Entitlements(source: FakeStoreFactsSource())
        await entitlements.refresh()
        Usage.shared.beginSession(cold: false)
        guard let monthly = entitlements.products.first(where: { $0.id == entitlements.offeredMonthlyID }) else {
            Issue.record("Monthly product did not load")
            return
        }
        let fromSheet = sheetCount("purchase.monthly.cancelled.fromMessageSheet")
        let cancelled = sheetCount("purchase.monthly.cancelled")
        entitlements.presentOnboardingPaywall()
        // The price screen's own cancel first: no sheet key.
        entitlements.purchaseStarted(monthly)
        let first = await entitlements.handlePurchase(monthly, .success(.userCancelled))
        #expect(first == .userCancelled)
        #expect(sheetCount("purchase.monthly.cancelled.fromMessageSheet") - fromSheet == 0)
        // The cancel of a purchase that the sheet started: one sheet key, and the old keys still count.
        entitlements.purchaseStarted(monthly, fromMessageSheet: true)
        let second = await entitlements.handlePurchase(monthly, .success(.userCancelled))
        #expect(second == .userCancelled)
        #expect(sheetCount("purchase.monthly.cancelled.fromMessageSheet") - fromSheet == 1)
        #expect(sheetCount("purchase.monthly.cancelled") - cancelled == 2)
        // The flag ended with the attempt: the next plain start and cancel add nothing to the sheet key.
        entitlements.purchaseStarted(monthly)
        _ = await entitlements.handlePurchase(monthly, .success(.userCancelled))
        #expect(sheetCount("purchase.monthly.cancelled.fromMessageSheet") - fromSheet == 1)
        entitlements.clearPaywall()
    }
}
