//
//  PhotoSeenFilterTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
import SwiftData
@testable import Cloudfull

/// 1.3.13: a filter's round end never clears the seen history of items outside the filter.
/// A real `apply(options:)` needs PhotoKit assets, so these tests drive the pure rule the deck uses at
/// the end of a round (`cycleEndAction`) against a real in-memory seen table. No action of it deletes a
/// row: only "Start again" does (see `PhotoSeenRuleTests`).
@Suite("PhotoSeenFilterTests", .serialized)
@MainActor
struct PhotoSeenFilterTests {

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([DeckState.self, DeckOrder.self, SeenEntry.self, LikedEntry.self, TrashEntry.self,
                             PhotoDeckState.self, PhotoSeenEntry.self, PhotoMetaRecord.self])
        return try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    private func photoStore(seen count: Int) async throws -> PhotoSeenStore {
        let store = PhotoSeenStore(modelContainer: try makeContainer())
        for i in 0..<count { await store.markSeen("p\(i)") }
        return store
    }

    @Test("100 seen rows, a filter with 5 matches, a fresh deal in Random: still 100 seen rows")
    func smallFilterFreshDealKeepsHistory() async throws {
        let store = try await photoStore(seen: 100)
        #expect(PhotoDeck.cycleEndAction(isLimited: false, isFiltered: true, replacingDeck: true) == .reshuffleFilteredInMemory)
        #expect(await store.allSeenKeys().count == 100)
    }

    @Test("A fully seen filtered pool re-deals in memory only, for a fresh deal and an extension",
          arguments: [true, false])
    func fullySeenFilteredPoolKeepsHistory(replacingDeck: Bool) async throws {
        let store = try await photoStore(seen: 100)
        let action = PhotoDeck.cycleEndAction(isLimited: false, isFiltered: true, replacingDeck: replacingDeck)
        #expect(action == .reshuffleFilteredInMemory)
        #expect(await store.allSeenKeys().count == 100)
    }

    // The pool's own filter decides the round end, not `activeOptions` (the race: the person turns
    // the filter off while a queued extension still works on the small filtered pool).
    @Test("The pool filter, not the new options, decides: a Favorites pool never shows the last page")
    func poolFilterDecidesCycleEnd() async throws {
        let store = try await photoStore(seen: 100)
        let poolFilters = PhotoFilters(types: [], favoritesOnly: true, onThisDate: false)
        let isFiltered = !poolFilters.isDefault          // what `dealWindow` reads (`poolFilters`)
        #expect(PhotoDeck.cycleEndAction(isLimited: false, isFiltered: isFiltered, replacingDeck: false) == .reshuffleFilteredInMemory)
        // With no filter change in progress the pool filter is the default.
        #expect(PhotoDeck.cycleEndAction(isLimited: false, isFiltered: !PhotoFilters.none.isDefault, replacingDeck: false) == .showSeenAll)
        #expect(await store.allSeenKeys().count == 100)
    }

    @Test("On this date by hand in Random with Full access: the first deal ignores seen memory")
    func onThisDateFirstDealIgnoresSeen() {
        #expect(PhotoDeck.ignoresSeenOnFirstDeal(replacingDeck: true, isFiltered: true, isLimited: false, onThisDate: true))
        // Every other input keeps the seen test.
        #expect(!PhotoDeck.ignoresSeenOnFirstDeal(replacingDeck: false, isFiltered: true, isLimited: false, onThisDate: true))
        #expect(!PhotoDeck.ignoresSeenOnFirstDeal(replacingDeck: true, isFiltered: false, isLimited: false, onThisDate: true))
        #expect(!PhotoDeck.ignoresSeenOnFirstDeal(replacingDeck: true, isFiltered: true, isLimited: true, onThisDate: true))
        #expect(!PhotoDeck.ignoresSeenOnFirstDeal(replacingDeck: true, isFiltered: true, isLimited: false, onThisDate: false))
    }

    @Test("The unfiltered Random round end under Full access shows the last page and keeps the table")
    func unfilteredCycleEndShowsTheLastPage() async throws {
        let store = try await photoStore(seen: 100)
        #expect(PhotoDeck.cycleEndAction(isLimited: false, isFiltered: false, replacingDeck: true) == .showSeenAll)
        #expect(PhotoDeck.cycleEndAction(isLimited: false, isFiltered: false, replacingDeck: false) == .showSeenAll)
        #expect(await store.allSeenKeys().count == 100)
    }
}
