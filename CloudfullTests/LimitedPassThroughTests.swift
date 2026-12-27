//
//  LimitedPassThroughTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
import SwiftData
import Photos
@testable import Cloudfull

/// 1.3.8: Limited access passes through. These tests cover the data-safety rules that go with it.
@Suite("LimitedPassThroughTests", .serialized)
@MainActor
struct LimitedPassThroughTests {

    private func makeContext() throws -> ModelContext {
        let schema = Schema([DeckState.self, DeckOrder.self, SeenEntry.self, LikedEntry.self, TrashEntry.self,
                             PhotoDeckState.self, PhotoSeenEntry.self, PhotoMetaRecord.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        return ModelContext(container)
    }

    @Test("Resolver: priming under .limited with no rotation candidates ends .clean and is safe to act on")
    func resolverPrimeLimitedClean() throws {
        let ctx = try makeContext()
        let resolver = AssetKeyResolver.shared
        let candidates = resolver.primeSynchronously(libraryIDs: ["A"], authStatus: .limited, modelContext: ctx)
        #expect(candidates.isEmpty)
        #expect(resolver.state == .clean)
        #expect(resolver.isDestructiveActionSafe)
    }

    @Test("Bin under .limited: the shared row resolves to a delete target, the not-shared row does not and is kept")
    func binSharedAndNotShared() throws {
        let ctx = try makeContext()
        ctx.insert(TrashEntry(assetKey: "shared", bytes: 10))
        ctx.insert(TrashEntry(assetKey: "hidden", bytes: 10))
        try ctx.save()
        let resolver = AssetKeyResolver.shared
        _ = resolver.primeSynchronously(libraryIDs: ["shared"], authStatus: .limited, modelContext: ctx)
        #expect(resolver.isDestructiveActionSafe)
        #expect(resolver.currentLocalIdentifier(assetKey: "shared", cloudKey: nil) == "shared")
        #expect(resolver.currentLocalIdentifier(assetKey: "hidden", cloudKey: nil) == nil, "a not-shared row is no delete target")
        #expect(try ctx.fetch(FetchDescriptor<TrashEntry>()).count == 2, "nothing removed the not-shared row")
    }

    @Test("A downgrade to limited does not make the resolver unsafe")
    func downgradeKeepsResolverSafe() throws {
        let ctx = try makeContext()
        let resolver = AssetKeyResolver.shared
        _ = resolver.primeSynchronously(libraryIDs: ["A"], authStatus: .authorized, modelContext: ctx)
        resolver.handleAuthDowngradeToLimited()
        #expect(resolver.isDestructiveActionSafe)
    }

    @Test("PhotoDeck cycle end: limited never clears seen history, even with seen keys beyond the pool")
    func photoDeckNeverClearsUnderLimited() {
        for isFiltered in [false, true] {
            #expect(PhotoDeck.cycleEndAction(isLimited: true, isFiltered: isFiltered, replacingDeck: true) == .resetInMemoryOnly)
            #expect(PhotoDeck.cycleEndAction(isLimited: true, isFiltered: isFiltered, replacingDeck: false) == .showLimitedEnd)
            #expect(PhotoDeck.usesCountTest(isLimited: true, isFiltered: isFiltered))
        }
        #expect(PhotoDeck.cycleEndAction(isLimited: false, isFiltered: false, replacingDeck: true) == .clearSeenHistory)
        #expect(PhotoDeck.cycleEndAction(isLimited: false, isFiltered: false, replacingDeck: false) == .clearSeenHistory)
    }

    @Test("The item count starts nil and the refresh that the bar's task runs fills it")
    func barCountFillsFromNil() async {
        let model = LimitedItemCount()
        #expect(model.count == nil)
        model.counter = { 12 }
        await model.refresh()   // the call the bar's `.task(id:)` makes
        #expect(model.count == 12)
        model.counter = { 1 }
        await model.refresh()
        #expect(model.count == 1)
        #expect(LimitedAccessBar.text(count: model.count ?? 0) == "You shared 1 item. Give Full Access to see everything.")
    }

    @Test("Video deck under limited writes no DeckOrder and no DeckState; under full it does")
    func deckWritesNothingUnderLimited() throws {
        let ctx = try makeContext()
        let limited = DeckViewModel(library: PhotoLibraryService.shared, modelContext: ctx)
        limited.limitedOverrideForTests = true
        let order = limited.fetchOrCreateDeckOrder()
        order.nextSlot = 42
        limited.saveDeck()
        limited.flushPendingWrites()
        #expect(try ctx.fetch(FetchDescriptor<DeckOrder>()).isEmpty, "no persisted DeckOrder under limited")
        #expect(limited.fetchOrCreateDeckOrder() === order, "the in-memory order is reused")

        let full = DeckViewModel(library: PhotoLibraryService.shared, modelContext: ctx)
        full.limitedOverrideForTests = false
        _ = full.fetchOrCreateDeckOrder()
        full.saveDeck()
        #expect(try ctx.fetch(FetchDescriptor<DeckOrder>()).count == 1, "full access persists as before")
    }
}

/// 1.3.8 follow-ups.
@Suite("LimitedFollowUpTests", .serialized)
@MainActor
struct LimitedFollowUpTests {

    @Test("N1: limited, every shared video seen: the deal ignores seen history (and clears nothing)")
    func limitedAllSeenDealsAgain() {
        let pool = ["a", "b"]
        let seen: Set<String> = ["a", "b", "z"]
        #expect(DeckViewModel.seenKeysForDeal(isLimited: true, poolIDs: pool, seenKeys: seen).isEmpty)
        #expect(DeckViewModel.seenKeysForDeal(isLimited: true, poolIDs: pool, seenKeys: ["a"]) == ["a"], "not all seen: unchanged")
        #expect(DeckViewModel.seenKeysForDeal(isLimited: false, poolIDs: pool, seenKeys: seen) == seen, "full access: unchanged")
        #expect(DeckViewModel.seenKeysForDeal(isLimited: true, poolIDs: [], seenKeys: seen) == seen, "empty pool: unchanged")
    }

    @Test("N3: markReprimePending makes the resolver unsafe at once; priming again makes it safe")
    func reprimePendingIsUnsafe() throws {
        let schema = Schema([DeckState.self, DeckOrder.self, SeenEntry.self, LikedEntry.self, TrashEntry.self,
                             PhotoDeckState.self, PhotoSeenEntry.self, PhotoMetaRecord.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let ctx = ModelContext(container)
        let resolver = AssetKeyResolver.shared
        _ = resolver.primeSynchronously(libraryIDs: ["A"], authStatus: .limited, modelContext: ctx)
        #expect(resolver.isDestructiveActionSafe)
        resolver.markReprimePending()
        #expect(!resolver.isDestructiveActionSafe)
        _ = resolver.primeSynchronously(libraryIDs: ["A", "B"], authStatus: .authorized, modelContext: ctx)
        #expect(resolver.isDestructiveActionSafe)
    }

    @Test("N5: the notice has its own tap key; the bar key counts only the bar")
    func noticeKey() {
        let name = "LimitedFollowUpTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        let usage = Usage(defaults: defaults)
        usage.beginSession(cold: true)
        usage.limitedNoticeTapped()
        #expect(usage.current.counts["limitedNotice.tapped"] == 1)
        #expect(usage.current.counts["limitedBar.tapped"] == nil)
    }
}

@Suite("BinNotSharedTests", .serialized)
@MainActor
struct BinNotSharedTests {
    @Test("Bin line: both text forms")
    func text() {
        #expect(BinNotSharedLine.text(count: 1) == "1 item is not shared and stays in the bin.")
        #expect(BinNotSharedLine.text(count: 2) == "2 items are not shared and stay in the bin.")
        #expect(BinNotSharedLine.text(count: 15) == "15 items are not shared and stay in the bin.")
    }

    @Test("Bin count: only rows that do not resolve count; none when all resolve")
    func count() {
        let live: Set<String> = ["a", "b"]
        #expect(TrashService.countNotShared(assetKeys: ["a", "b", "c", "d"], resolves: { live.contains($0) }) == 2)
        #expect(TrashService.countNotShared(assetKeys: ["a", "b"], resolves: { live.contains($0) }) == 0)
        #expect(TrashService.countNotShared(assetKeys: [], resolves: { live.contains($0) }) == 0)
    }

    @Test("Language row: the value is the language's own name, capitalized; the tap has its own key")
    func languageRow() {
        #expect(AppLanguageName.name(forLanguageCode: "en") == "English")
        #expect(AppLanguageName.name(forLanguageCode: "de") == "Deutsch")
        #expect(AppLanguageName.name(forLanguageCode: "es") == "Español")
        #expect(AppLanguageName.name(forLanguageCode: "ja") == "日本語")
        #expect(!AppLanguageName.current.isEmpty)
        let name = "LanguageRowTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        let usage = Usage(defaults: defaults)
        usage.beginSession(cold: true)
        usage.settingsLanguageTapped()
        #expect(usage.current.counts["settings.language.tapped"] == 1)
    }
}
