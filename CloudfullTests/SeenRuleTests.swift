//
//  SeenRuleTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
import SwiftData
@testable import Cloudfull

/// "Show everything once": an item comes back only after everything was seen. These tests drive a real
/// `DeckViewModel` with a made-up library (`indexForTests`), its own store, resolver, options and defaults.
@Suite("SeenRuleTests", .serialized)
@MainActor
struct SeenRuleTests {

    // MARK: - Set-up

    /// Ids `v0…`, 1920 x 1080 and 10 s. The first `shrinkable` of them are 3840 x 2160.
    private func videos(_ count: Int, shrinkable: Int = 0) -> [VideoFacts] {
        (0..<count).map { i in
            VideoFacts(id: "v\(i)", pixelWidth: i < shrinkable ? 3840 : 1920, pixelHeight: i < shrinkable ? 2160 : 1080,
                       duration: 10, mediaSubtypes: [], creationDate: nil)
        }
    }

    /// What one install keeps between launches.
    @MainActor
    final class Install {
        let container: ModelContainer
        let context: ModelContext
        let defaults: UserDefaults
        let options: FeedOptionsStore

        init() throws {
            let schema = Schema([DeckState.self, DeckOrder.self, SeenEntry.self, LikedEntry.self, TrashEntry.self,
                                 PhotoDeckState.self, PhotoSeenEntry.self, PhotoMetaRecord.self])
            container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true,
                                                                                          cloudKitDatabase: .none))
            context = ModelContext(container)
            let suite = "SeenRuleTests.\(UUID().uuidString)"
            defaults = UserDefaults(suiteName: suite)!
            defaults.removePersistentDomain(forName: suite)
            options = FeedOptionsStore(defaults: defaults)
        }

        func deck(_ library: [VideoFacts], limited: Bool = false) -> DeckViewModel {
            let deck = DeckViewModel(library: PhotoLibraryService.shared, modelContext: context,
                                     optionsStore: options, resolver: AssetKeyResolver(), defaults: defaults)
            deck.indexForTests = library
            deck.limitedOverrideForTests = limited
            return deck
        }

        func addRows(_ ids: [String]) throws {
            for id in ids { context.insert(SeenEntry(assetKey: id)) }
            try context.save()
        }

        func rows() throws -> Int { try context.fetchCount(FetchDescriptor<SeenEntry>()) }
    }

    /// Where the person is in the feed.
    @MainActor
    final class Person {
        let deck: DeckViewModel
        private var at: String?

        init(_ deck: DeckViewModel) { self.deck = deck }

        /// The page after the current one, waiting at most 3 s for the deck to grow.
        func next() async -> DeckEntry? {
            for _ in 0..<600 {
                if let at {
                    if let i = deck.deck.firstIndex(where: { $0.id == at }), deck.deck.indices.contains(i + 1) {
                        return deck.deck[i + 1]
                    }
                } else if let first = deck.deck.first {
                    return first
                }
                try? await Task.sleep(nanoseconds: 5_000_000)
            }
            return nil
        }

        func go(to entry: DeckEntry) {
            at = entry.id
            deck.pageBecameCurrent(entry.id)
        }

        /// Swipes as a person does: each page is on screen long enough to count.
        @discardableResult
        func watch(pages: Int) async -> [String] {
            await swipe(pages: pages) { deck.markSeen($0) }
        }

        /// Swipes on before the half second.
        @discardableResult
        func pass(pages: Int) async -> [String] { await swipe(pages: pages) { _ in } }

        func swipe(pages: Int, on page: (String) -> Void) async -> [String] {
            var shown: [String] = []
            for _ in 0..<pages {
                guard let entry = await next() else { break }
                go(to: entry)
                page(entry.assetID)
                shown.append(entry.assetID)
            }
            await deck.drainForTests()
            return shown
        }
    }

    private func start(_ deck: DeckViewModel) async {
        deck.start()
        await deck.drainForTests()
    }

    private func turnShrinkableOn(_ install: Install, _ deck: DeckViewModel) async {
        install.options.toggleShrinkable()
        deck.apply(options: install.options.options)
        await deck.drainForTests()
    }

    private func sort(_ sort: FeedSort, _ install: Install, _ deck: DeckViewModel) async {
        install.options.setSort(sort)
        deck.apply(options: install.options.options)
        await deck.drainForTests()
    }

    // MARK: - A filter erases nothing

    @Test("The end of the person's own filter keeps the record and plays the filter again")
    func filterEndKeepsTheRecord() async throws {
        let install = try Install()
        let deck = install.deck(videos(100, shrinkable: 5))
        await start(deck)
        await turnShrinkableOn(install, deck)
        let shown = await Person(deck).watch(pages: 6)
        #expect(shown.count == 6)
        #expect(Set(shown.prefix(5)) == Set((0..<5).map { "v\($0)" }))
        #expect(shown.last.map { shown.prefix(5).contains($0) } == true)
        #expect(try install.rows() == 5)
    }

    @Test("A fully seen filter is not empty")
    func fullySeenFilterIsNotEmpty() async throws {
        let install = try Install()
        try install.addRows((0..<5).map { "v\($0)" })
        let deck = install.deck(videos(100, shrinkable: 5))
        await start(deck)
        await turnShrinkableOn(install, deck)
        #expect(deck.deck.count == 5)
    }

    @Test("A launch in a fully seen filter erases nothing")
    func filterAtLaunchErasesNothing() async throws {
        let install = try Install()
        try install.addRows((0..<100).map { "v\($0)" })
        install.options.toggleShrinkable()
        let deck = install.deck(videos(100, shrinkable: 5))
        await start(deck)
        #expect(try install.rows() == 100)
        #expect(deck.deck.count == 5)
    }

    // MARK: - The app's own filter

    @Test("The app's own filter comes off when all of it was seen, and the rest follows without a repeat")
    func appFilterComesOffWhenAllSeen() async throws {
        let install = try Install()
        #expect(install.options.applyFirstOpenShrinkable())
        let deck = install.deck(videos(60, shrinkable: 15))
        await start(deck)
        let shown = await Person(deck).watch(pages: 60)
        #expect(shown.count == 60)
        #expect(Set(shown).count == 60)
        #expect(!install.options.options.filters.shrinkable)
    }

    @Test("The app's own filter comes off when all of it was kept")
    func appFilterComesOffWhenAllKept() async throws {
        let install = try Install()
        #expect(install.options.applyFirstOpenShrinkable())
        let deck = install.deck(videos(60, shrinkable: 15))
        await start(deck)
        let shown = await Person(deck).swipe(pages: 15) { deck.like(assetID: $0) }
        #expect(shown.count == 15)
        #expect(!install.options.options.filters.shrinkable)
        #expect(deck.deck.count == 60)
        #expect(!deck.isPoolExhausted)
    }

    @Test("A start reads the library once, also when the app's filter matches nothing")
    func startReadsTheLibraryOnce() async throws {
        let install = try Install()
        #expect(install.options.applyFirstOpenShrinkable())
        let deck = install.deck(videos(20))
        await start(deck)
        #expect(deck.libraryReads == 1)
        #expect(deck.deck.count == 20)
    }

    // MARK: - Half a second

    @Test("Nothing counts while something covers the feed, and a page that was left does not count")
    func nothingIsSeenBehindACover() async throws {
        defer { FeedHold.shared.set(false) }
        FeedHold.shared.set(true)
        var result: Bool?
        let waiting = Task { @MainActor in result = await FeedHold.halfSecondInView() }
        try await Task.sleep(nanoseconds: 1_200_000_000)
        #expect(result == nil)
        FeedHold.shared.set(false)
        await waiting.value
        #expect(result == true)

        let left = Task { @MainActor in await FeedHold.halfSecondInView() }
        try await Task.sleep(nanoseconds: 100_000_000)
        left.cancel()
        #expect(await left.value == false)
    }

    // MARK: - Seen in every sort

    @Test("What is watched in Newest is saved, and Random leaves it out")
    func dateSortSavesSeen() async throws {
        let install = try Install()
        install.options.setSort(.dateNewest)
        let deck = install.deck(videos(10))
        await start(deck)
        await Person(deck).watch(pages: 3)
        await sort(.random, install, deck)
        #expect(deck.deck.count == 7)
    }

    @Test("A flick through Newest and back marks nothing")
    func flickInNewestMarksNothing() async throws {
        let install = try Install()
        install.options.setSort(.dateNewest)
        let deck = install.deck(videos(30))
        await start(deck)
        await Person(deck).pass(pages: 30)
        for entry in deck.deck.reversed() { deck.pageBecameCurrent(entry.id) }
        await deck.drainForTests()
        await sort(.random, install, deck)
        #expect(try install.rows() == 0)
        #expect(deck.deck.count == 30)
    }

    // MARK: - Fast swipes

    @Test("A video passed too fast comes back once, at the end of the round")
    func fastPassComesBackOnce() async throws {
        let install = try Install()
        let deck = install.deck(videos(5))
        await start(deck)
        let person = Person(deck)
        let passed = await person.pass(pages: 1)
        await person.watch(pages: 4)
        let sixth = await person.next()
        #expect(sixth?.assetID == passed.first)
        #expect(deck.deck.count == 6)
    }

    @Test("A swipe back is not a second turn")
    func swipeBackIsNotASecondTurn() async throws {
        let install = try Install()
        let deck = install.deck(videos(10))
        await start(deck)
        await Person(deck).pass(pages: 4)
        for i in [2, 1, 0] { deck.pageBecameCurrent(deck.deck[i].id) }
        await deck.drainForTests()
        #expect(try install.rows() == 0)
    }

    @Test("When few are left, their ids are stored, not a whole cycle with exceptions")
    func fewLeftStoresFewIDs() async throws {
        let install = try Install()
        let deck = install.deck(videos(100))
        await start(deck)
        let person = Person(deck)
        await person.pass(pages: 1)
        await person.watch(pages: 99)
        let order = try #require(install.context.fetch(FetchDescriptor<DeckOrder>()).first)
        #expect(order.exceptionIDs.isEmpty)
        #expect(order.literalIDs.count == 1)
    }
}
