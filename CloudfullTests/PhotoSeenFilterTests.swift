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

/// 1.3.13: a filter's cycle end never clears the seen history of items outside the filter.
/// A real `apply(options:)` needs PhotoKit assets, so these tests drive the two pure rules the deck
/// uses at its cycle-end test (`usesCountTest`, `cycleEndAction`) against a real in-memory seen
/// table. `storeSide` copies what `PhotoDeck.dealWindow` does to the table for each action.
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

    /// What `dealWindow` does to the seen table at a cycle end. Only `.clearSeenHistory` reaches
    /// `clearCycle()`, which deletes every `PhotoSeenEntry` row.
    private func storeSide(_ action: PhotoDeck.CycleEndAction, _ store: PhotoSeenStore) async {
        if action == .clearSeenHistory { await store.clearAllSeen() }
    }

    /// The count test as `dealWindow` runs it (line 869 area).
    private func countTestEnds(consumed: Int, pool: Int, isLimited: Bool, isFiltered: Bool) -> Bool {
        pool > 0 && PhotoDeck.usesCountTest(isLimited: isLimited, isFiltered: isFiltered) && consumed >= pool
    }

    // Fails today: `usesCountTest` and the `isFiltered:` label do not exist; by value, today's
    // count test (100 >= 5) ends the cycle and `cycleEndAction` gives `.clearSeenHistory` → 0 rows.
    // Two separate failure points: the count test result, and the rows left after the action that
    // the real rule returns (the action is always applied, not only when the count test ends).
    @Test("100 seen rows, a filter with 5 matches, a fresh deal in Random: still 100 seen rows")
    func smallFilterFreshDealKeepsHistory() async throws {
        let store = try await photoStore(seen: 100)
        let ends = countTestEnds(consumed: 100, pool: 5, isLimited: false, isFiltered: true)
        #expect(!ends, "the count test must not run under a filter with Full access")
        let action = PhotoDeck.cycleEndAction(isLimited: false, isFiltered: true, replacingDeck: true)
        await storeSide(action, store)
        #expect(await store.allSeenKeys().count == 100, "the rows must survive the cycle-end action \(action)")
    }

    // Fails today: the `isFiltered:` label and `.reshuffleFilteredInMemory` do not exist; by value,
    // today every Full-access cycle end gives `.clearSeenHistory` → 0 rows.
    // The row count after `storeSide` fails alone if the action is any clearing action.
    @Test("A fully seen filtered pool re-deals in memory only, for a fresh deal and an extension",
          arguments: [true, false])
    func fullySeenFilteredPoolKeepsHistory(replacingDeck: Bool) async throws {
        let store = try await photoStore(seen: 100)
        let action = PhotoDeck.cycleEndAction(isLimited: false, isFiltered: true, replacingDeck: replacingDeck)
        await storeSide(action, store)
        #expect(await store.allSeenKeys().count == 100, "the rows must survive the cycle-end action \(action)")
        #expect(action == .reshuffleFilteredInMemory)
    }

    // The pool's own filter decides the cycle end, not `activeOptions` (the race: the person turns
    // the filter off while a queued extension still works on the small filtered pool).
    @Test("The pool filter, not the new options, decides: a Favorites pool never clears the table")
    func poolFilterDecidesCycleEnd() async throws {
        let store = try await photoStore(seen: 100)
        let poolFilters = PhotoFilters(types: [], favoritesOnly: true, onThisDate: false)
        let isFiltered = !poolFilters.isDefault          // what `dealWindow` reads (`poolFilters`)
        let action = PhotoDeck.cycleEndAction(isLimited: false, isFiltered: isFiltered, replacingDeck: false)
        await storeSide(action, store)
        #expect(await store.allSeenKeys().count == 100)
        // With no filter change in progress the pool filter is the default: the old path.
        #expect(PhotoDeck.cycleEndAction(isLimited: false, isFiltered: !PhotoFilters.none.isDefault, replacingDeck: false) == .clearSeenHistory)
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

    // Fails today: does not compile (new labels). The value checks guard against a regression of
    // the legitimate unfiltered cycle end, which must still clear the table.
    @Test("The unfiltered Random cycle end under Full access still clears the seen table")
    func unfilteredCycleEndStillClears() async throws {
        let store = try await photoStore(seen: 100)
        #expect(countTestEnds(consumed: 100, pool: 100, isLimited: false, isFiltered: false))
        #expect(!countTestEnds(consumed: 99, pool: 100, isLimited: false, isFiltered: false))
        #expect(PhotoDeck.cycleEndAction(isLimited: false, isFiltered: false, replacingDeck: true) == .clearSeenHistory)
        let action = PhotoDeck.cycleEndAction(isLimited: false, isFiltered: false, replacingDeck: false)
        #expect(action == .clearSeenHistory)
        await storeSide(action, store)
        #expect(await store.allSeenKeys().isEmpty)
    }

    // Fails today: `usesCountTest` does not exist. Limited keeps the count test with or without a filter.
    @Test("Limited access keeps the count test, with or without a filter")
    func limitedKeepsCountTest() {
        #expect(countTestEnds(consumed: 5, pool: 5, isLimited: true, isFiltered: true))
        #expect(countTestEnds(consumed: 5, pool: 5, isLimited: true, isFiltered: false))
    }

    // Fails today: `launchCycleClearIDs` does not exist; by value, today's line 392 clears `idsSet`
    // (all 100 videos) → 0 rows.
    @Test("Videos: a cold launch with a fully seen 5-video filter clears only those 5 seen rows")
    func videoLaunchClearIsScopedToFilter() async throws {
        let store = SeenStore(modelContainer: try makeContainer())
        let all = Set((0..<100).map { "v\($0)" })
        for id in all { await store.markSeen(id) }
        let excluded = all.subtracting((0..<5).map { "v\($0)" })   // the filter matches v0...v4
        let cycleIDs = DeckViewModel.launchCycleClearIDs(libraryIDs: all, filterExcludedIDs: excluded)
        #expect(cycleIDs == Set((0..<5).map { "v\($0)" }))
        _ = await store.clearSeen(in: cycleIDs)
        #expect(await store.seenKeys(limitedTo: all).count == 95)
    }

    // Fails today: `launchCycleClearIDs` does not exist. With no filter the clear is the whole library, as before.
    @Test("Videos: with no filter the cold-launch clear is every library id, as before")
    func videoLaunchClearUnfilteredUnchanged() async throws {
        let store = SeenStore(modelContainer: try makeContainer())
        let all = Set((0..<100).map { "v\($0)" })
        for id in all { await store.markSeen(id) }
        let cycleIDs = DeckViewModel.launchCycleClearIDs(libraryIDs: all, filterExcludedIDs: [])
        #expect(cycleIDs == all)
        _ = await store.clearSeen(in: cycleIDs)
        #expect(await store.seenKeys(limitedTo: all).isEmpty)
    }
}
