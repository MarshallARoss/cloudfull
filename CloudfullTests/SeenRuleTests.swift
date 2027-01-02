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
import SwiftUI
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
        /// The resolver of the deck made last.
        private(set) var resolver = AssetKeyResolver()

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
            resolver = AssetKeyResolver()
            let deck = DeckViewModel(library: PhotoLibraryService.shared, modelContext: context,
                                     optionsStore: options, resolver: resolver, defaults: defaults)
            deck.indexForTests = library
            deck.limitedOverrideForTests = limited
            return deck
        }

        /// Rows in the order of `ids`: the first is the oldest. `from` moves them later.
        func addRows(_ ids: [String], from: Int = 0) throws {
            for (i, id) in ids.enumerated() {
                let row = SeenEntry(assetKey: id)
                row.seenAt = Date(timeIntervalSince1970: Double(from + i))
                context.insert(row)
            }
            try context.save()
        }

        /// What a trash tap does.
        func bin(_ id: String, _ deck: DeckViewModel) throws {
            context.insert(TrashEntry(assetKey: id, bytes: 0))
            try context.save()
            resolver.noteQueued(assetKey: id, cloudKey: nil)
            deck.removeFromFuture(assetID: id)
        }

        /// What a Restore in the bin does.
        func restore(_ id: String, _ deck: DeckViewModel) throws {
            for row in try context.fetch(FetchDescriptor<TrashEntry>()) where row.assetKey == id { context.delete(row) }
            try context.save()
            resolver.noteUnqueued(assetKey: id, cloudKey: nil)
            deck.refreshPoolAfterExternalChange()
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
                        // The end of the deck asks for more only when no extension is still on its way.
                        if i + 2 == deck.deck.count { await deck.drainForTests() }
                        return deck.deck[i + 1]
                    }
                } else if let first = deck.deck.first {
                    return first
                }
                if deck.isSeenAll { return nil }   // nothing follows but the last page
                try? await Task.sleep(nanoseconds: 5_000_000)
            }
            return nil
        }

        func go(to entry: DeckEntry) {
            at = entry.id
            deck.pageBecameCurrent(entry.id)
        }

        func goToLastPage() async {
            deck.pageBecameCurrent(DeckViewModel.seenAllPageID)
            await deck.drainForTests()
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

    // MARK: - A launch

    /// Ends the first launch and starts a second one on the same store.
    private func relaunch(_ install: Install, after deck: DeckViewModel, _ library: [VideoFacts]) async -> DeckViewModel {
        deck.flushPendingWrites()
        await deck.drainForTests()
        let second = install.deck(library)
        await start(second)
        return second
    }

    /// The asset ids above and from the current page.
    private func around(_ deck: DeckViewModel) -> (behind: [String], ahead: [String]) {
        guard let at = deck.deck.firstIndex(where: { $0.id == deck.currentEntryID }) else { return ([], []) }
        return (deck.deck[..<at].map(\.assetID), deck.deck[at...].map(\.assetID))
    }

    @Test("A launch opens on the next unseen video, and the last one is a swipe back")
    func launchOpensOnNextUnseen() async throws {
        let install = try Install()
        let first = install.deck(videos(20))
        await start(first)
        await Person(first).watch(pages: 5)
        let dealt = first.deck.map(\.assetID)
        let second = await relaunch(install, after: first, videos(20))
        #expect(around(second).ahead.first == dealt[5])
        #expect(around(second).behind.last == dealt[4])
    }

    @Test("What was seen in a date sort is not ahead after a launch")
    func seenInDateSortIsSkippedAfterLaunch() async throws {
        let install = try Install()
        let first = install.deck(videos(20))
        await start(first)
        await Person(first).watch(pages: 1)
        let dealt = first.deck.map(\.assetID)
        try install.addRows(Array(dealt[1...3]))
        let second = await relaunch(install, after: first, videos(20))
        #expect(around(second).ahead.first == dealt[4])
        #expect(Set(around(second).ahead).isDisjoint(with: dealt[0...3]))
    }

    @Test("What was passed too fast is ahead after a launch, once each")
    func passedFastComesBackAfterLaunch() async throws {
        let install = try Install()
        let first = install.deck(videos(30))
        await start(first)
        let person = Person(first)
        let passed = await person.pass(pages: 2)
        await person.watch(pages: 5)
        let second = await relaunch(install, after: first, videos(30))
        for id in passed { #expect(around(second).ahead.filter { $0 == id }.count == 1) }
        #expect(around(second).ahead.count == 25)
    }

    @Test("A shrunk copy is not new")
    func shrunkCopyIsNotNew() async throws {
        let install = try Install()
        let deck = install.deck(videos(10))
        await start(deck)
        await Person(deck).watch(pages: 1)
        deck.indexForTests = videos(10) + [video("copy")]
        deck.markSeen("copy")
        await deck.performLibraryChange()
        #expect(!deck.deck.contains { $0.assetID == "copy" })
    }

    // MARK: - Nothing that still waits is dealt again

    private func video(_ id: String) -> VideoFacts {
        VideoFacts(id: id, pixelWidth: 1920, pixelHeight: 1080, duration: 10, mediaSubtypes: [], creationDate: nil)
    }

    /// The asset ids from the current page to the end of the deck.
    private func waiting(_ deck: DeckViewModel) -> [String] {
        guard let at = deck.deck.firstIndex(where: { $0.id == deck.currentEntryID }) else { return [] }
        return deck.deck[at...].map(\.assetID)
    }

    @Test("Keep and undo after new shared videos deals nothing twice")
    func keepAndUndoAboveNewVideos() async throws {
        let install = try Install()
        let deck = install.deck(videos(5), limited: true)
        await start(deck)
        let person = Person(deck)
        await person.watch(pages: 5)
        deck.indexForTests = videos(5) + ["n0", "n1", "n2"].map(video)
        await deck.performLibraryChange()
        let seen = try #require(await person.watch(pages: 1).first)
        deck.like(assetID: seen)
        deck.unlike(assetID: seen)
        await deck.drainForTests()
        #expect(waiting(deck).count == 3)
        #expect(Set(waiting(deck)).count == waiting(deck).count)
    }

    @Test("A Restore from the end card with new videos below deals nothing twice")
    func restoreAboveNewVideos() async throws {
        let install = try Install()
        let deck = install.deck(videos(3))
        await start(deck)
        let first = try #require(deck.deck.first)
        deck.pageBecameCurrent(first.id)
        for id in ["v0", "v1", "v2"] { try install.bin(id, deck) }
        deck.pageBecameCurrent(first.id)
        await deck.drainForTests()
        #expect(deck.isPoolExhausted)
        deck.indexForTests = videos(3) + ["n0", "n1", "n2"].map(video)
        await deck.performLibraryChange()
        #expect(!deck.isPoolExhausted)
        try install.restore(first.assetID == "v0" ? "v1" : "v0", deck)
        await deck.drainForTests()
        #expect(Set(waiting(deck)).count == waiting(deck).count)
    }

    @Test("Restores from the last page, one after the other, deal nothing twice", arguments: [2, 3])
    func restoresOneAfterTheOther(count: Int) async throws {
        let install = try Install()
        let binned = (0..<count).map { "v\($0)" }
        for id in binned { install.context.insert(TrashEntry(assetKey: id, bytes: 0)) }   // binned, never watched
        try install.context.save()
        let deck = install.deck(videos(6))
        await start(deck)
        let person = Person(deck)
        await person.watch(pages: 6)
        await person.goToLastPage()
        #expect(deck.isSeenAll)
        let before = deck.deck.count
        for id in binned { try install.restore(id, deck) }
        await deck.drainForTests()
        #expect(deck.deck.dropFirst(before).map(\.assetID).sorted() == binned)
    }

    @Test("A flicked video that is watched after a swipe back does not come again")
    func watchedOnTheWayBack() async throws {
        let install = try Install()
        let deck = install.deck(videos(5))
        await start(deck)
        let person = Person(deck)
        await person.watch(pages: 3)
        let flicked = try #require(await person.pass(pages: 1).first)
        await person.watch(pages: 1)
        #expect(deck.deck.count == 6)   // the extra turn is dealt
        person.go(to: deck.deck[3])
        deck.markSeen(flicked)
        await deck.drainForTests()
        #expect(deck.deck.count == 5)
        person.go(to: deck.deck[4])
        await deck.drainForTests()
        #expect(deck.isSeenAll)
        #expect(deck.deck.count == 5)
    }

    @Test("A Restore into an empty feed shows the video")
    func restoreIntoAnEmptyFeed() async throws {
        let install = try Install()
        for id in ["v0", "v1", "v2"] { install.context.insert(TrashEntry(assetKey: id, bytes: 0)) }
        try install.context.save()
        let deck = install.deck(videos(3))
        await start(deck)
        #expect(deck.deck.isEmpty)
        try install.restore("v1", deck)
        await deck.drainForTests()
        #expect(deck.deck.map(\.assetID) == ["v1"])
        #expect(deck.currentEntryID == deck.deck.first?.id)
    }

    @Test("The last page follows when everything below is deleted in Photos")
    func tailDeletedInPhotos() async throws {
        let install = try Install()
        let deck = install.deck(videos(5))
        await start(deck)
        let shown = await Person(deck).watch(pages: 1)
        deck.indexForTests = videos(5).filter { shown.contains($0.id) }
        await deck.performLibraryChange()
        await deck.drainForTests()
        #expect(deck.isSeenAll)
    }

    @Test("A fully seen filter does not open with the video on screen after a pull to refresh")
    func refreshDoesNotOpenWithTheSameVideo() async throws {
        let install = try Install()
        try install.addRows((0..<5).map { "v\($0)" })
        let deck = install.deck(videos(20, shrinkable: 5))
        await start(deck)
        await turnShrinkableOn(install, deck)
        for _ in 0..<40 {
            let onScreen = try #require(deck.deck.first)
            deck.pageBecameCurrent(onScreen.id)
            await deck.refresh()
            await deck.drainForTests()
            #expect(deck.deck.first?.assetID != onScreen.assetID)
        }
    }

    // MARK: - The last page

    /// A person who watched `count` videos to the end and stands on the last page.
    private func watchedToTheEnd(_ count: Int, _ install: Install) async -> (DeckViewModel, Person) {
        let deck = install.deck(videos(count))
        await start(deck)
        let person = Person(deck)
        await person.watch(pages: count)
        await person.goToLastPage()
        return (deck, person)
    }

    @Test("The last page comes after the last video", arguments: [5, 60, 1_000])
    func lastPageComesAfterTheLastVideo(count: Int) async throws {
        let install = try Install()
        let deck = install.deck(videos(count))
        await start(deck)
        let shown = await Person(deck).watch(pages: count)
        #expect(Set(shown).count == count)
        #expect(deck.isSeenAll)
        #expect(deck.deck.count == count)
        #expect(try install.rows() == count)
    }

    @Test("A launch with everything seen opens on the last page and saves nothing")
    func launchWithEverythingSeenShowsThePage() async throws {
        let install = try Install()
        try install.addRows((0..<60).map { "v\($0)" })
        let deck = install.deck(videos(60))
        await start(deck)
        #expect(deck.deck.isEmpty)
        #expect(deck.isSeenAll)
        #expect(try install.rows() == 60)
    }

    @Test("A second fast pass counts, so a round of flicks ends")
    func secondFastPassCounts() async throws {
        let install = try Install()
        let deck = install.deck(videos(5))
        await start(deck)
        let person = Person(deck)
        let shown = await person.pass(pages: 20)
        #expect(shown.count == 10)
        #expect(Set(shown).allSatisfy { id in shown.filter { $0 == id }.count == 2 })
        await person.goToLastPage()
        #expect(deck.isSeenAll)
        #expect(deck.deck.count == 10)
        #expect(try install.rows() == 5)
    }

    @Test("Start again keeps the newest half away from the start")
    func startAgainKeepsRecentOnesAway() async throws {
        let install = try Install()
        try install.addRows((0..<100).map { "v\($0)" })
        let deck = install.deck(videos(100))
        await start(deck)
        deck.startAgain()
        deck.startAgain()   // a second tap does nothing
        await deck.drainForTests()
        #expect(!deck.isSeenAll)
        #expect(!deck.isApplyingOptions)
        #expect(deck.deck.count == 100)
        #expect(deck.currentEntryID == deck.deck.first?.id)
        #expect(Set(deck.deck.prefix(50).map(\.assetID)) == Set((0..<50).map { "v\($0)" }))
        #expect(try install.rows() == 0)
    }

    @Test("Rows of videos that are gone do not use up what Start again holds back")
    func startAgainHoldsBackOnlyWhatIsLeft() async throws {
        let install = try Install()
        try install.addRows((0..<100).map { "v\($0)" })
        try install.addRows((0..<600).map { "gone\($0)" }, from: 1_000)
        let deck = install.deck(videos(100))
        await start(deck)
        deck.startAgain()
        await deck.drainForTests()
        #expect(Set(deck.deck.prefix(50).map(\.assetID)) == Set((0..<50).map { "v\($0)" }))
        #expect(try install.rows() == 0)
    }

    @Test("The new round is the same after a launch")
    func startAgainSurvivesALaunch() async throws {
        let install = try Install()
        try install.addRows((0..<100).map { "v\($0)" })
        let first = install.deck(videos(100))
        await start(first)
        first.startAgain()
        await first.drainForTests()
        first.flushPendingWrites()
        let second = install.deck(videos(100))
        await start(second)
        #expect(second.deck.map(\.assetID) == first.deck.map(\.assetID))
    }

    @Test("A new video takes the last page away, and the feed goes to it")
    func newVideoTakesThePageAway() async throws {
        let install = try Install()
        let (deck, _) = await watchedToTheEnd(5, install)
        deck.indexForTests = videos(5) + [VideoFacts(id: "n0", pixelWidth: 1920, pixelHeight: 1080, duration: 10,
                                                     mediaSubtypes: [], creationDate: nil)]
        await deck.performLibraryChange()
        await deck.drainForTests()
        #expect(!deck.isSeenAll)
        #expect(deck.deck.count == 6)
        #expect(deck.deck.last?.assetID == "n0")
        #expect(deck.currentEntryID == deck.deck.last?.id)
    }

    @Test("A new video after a launch on the last page")
    func newVideoAfterALaunchOnThePage() async throws {
        let install = try Install()
        try install.addRows((0..<5).map { "v\($0)" })
        let deck = install.deck(videos(5))
        await start(deck)
        deck.indexForTests = videos(6)
        await deck.performLibraryChange()
        #expect(!deck.isSeenAll)
        #expect(deck.deck.map(\.assetID) == ["v5"])
        #expect(deck.currentEntryID == deck.deck.first?.id)
    }

    @Test("A video deleted in Photos leaves the last page up")
    func deletedVideoLeavesThePageUp() async throws {
        let install = try Install()
        let (deck, _) = await watchedToTheEnd(5, install)
        let current = deck.currentEntryID
        let last = try #require(deck.deck.last?.assetID)
        deck.indexForTests = videos(5).filter { $0.id != last }
        await deck.performLibraryChange()
        await deck.drainForTests()
        #expect(deck.isSeenAll)
        #expect(deck.deck.count == 4)
        #expect(deck.currentEntryID == current)
    }

    @Test("Undo from the bin: the page goes only for a video that was not seen", arguments: [false, true])
    func undoFromBinAsksAgain(hasRow: Bool) async throws {
        let install = try Install()
        let deck = install.deck(videos(5))
        await start(deck)
        let person = Person(deck)
        await person.watch(pages: 4)
        let last = try #require(await person.next())
        person.go(to: last)
        await deck.drainForTests()
        #expect(deck.isSeenAll)
        if hasRow { deck.markSeen(last.assetID) }
        try install.bin(last.assetID, deck)
        await person.goToLastPage()
        deck.pruneQueuedPages(keeping: DeckViewModel.seenAllPageID)
        #expect(!deck.deck.contains { $0.assetID == last.assetID })
        try install.restore(last.assetID, deck)
        await deck.drainForTests()
        #expect(deck.isSeenAll == hasRow)
        #expect(deck.deck.contains { $0.assetID == last.assetID } != hasRow)
        if !hasRow {
            #expect(deck.deck.last?.assetID == last.assetID)
            #expect(deck.currentEntryID == deck.deck.last?.id)
        }
    }

    @Test("The last video, flicked past, comes back once")
    func lastVideoFlickedPastComesBackOnce() async throws {
        let install = try Install()
        let deck = install.deck(videos(5))
        await start(deck)
        let person = Person(deck)
        await person.watch(pages: 4)
        let last = try #require(await person.next())
        person.go(to: last)
        await deck.drainForTests()
        #expect(deck.isSeenAll)
        await person.goToLastPage()
        #expect(!deck.isSeenAll)
        #expect(try install.rows() == 4)
        #expect(deck.deck.count == 6)
        #expect(deck.deck.last?.assetID == last.assetID)
        #expect(deck.currentEntryID == deck.deck.last?.id)

        let sixth = try #require(await person.next())
        person.go(to: sixth)
        await deck.drainForTests()
        await person.goToLastPage()
        #expect(try install.rows() == 5)
        #expect(deck.deck.count == 6)
        #expect(deck.isSeenAll)
    }

    @Test("Limited access never shows the last page")
    func noPageUnderLimited() async throws {
        let install = try Install()
        let deck = install.deck(videos(5), limited: true)
        await start(deck)
        await Person(deck).watch(pages: 5)
        #expect(!deck.isSeenAll)
        #expect(deck.isPoolExhausted)
        #expect(try install.rows() == 5)
    }

    @Test("The person's own filter never shows the last page")
    func noPageInAFilter() async throws {
        let install = try Install()
        try install.addRows((0..<100).map { "v\($0)" })
        install.options.toggleShrinkable()
        let deck = install.deck(videos(100, shrinkable: 5))
        await start(deck)
        #expect(!deck.isSeenAll)
        #expect(deck.deck.count == 5)
    }

    /// Three videos, each one watched. The first two are kept or binned at once, the third on the last page.
    private func emptyTheFeed(delete: Bool, _ install: Install) async throws -> (DeckViewModel, String) {
        let deck = install.deck(videos(3))
        await start(deck)
        let person = Person(deck)
        var shown: [String] = []
        for i in 0..<3 {
            let entry = try #require(await person.next())
            person.go(to: entry)
            deck.markSeen(entry.assetID)
            shown.append(entry.assetID)
            if i < 2 {
                if delete { try install.bin(entry.assetID, deck) } else { deck.like(assetID: entry.assetID) }
            }
        }
        await deck.drainForTests()
        #expect(deck.isSeenAll)
        await person.goToLastPage()
        if delete { try install.bin(shown[2], deck) } else { deck.like(assetID: shown[2]) }
        await deck.drainForTests()
        return (deck, shown[2])
    }

    @Test("Everything kept or binned: no last page, and Start again does nothing", arguments: [false, true])
    func noPageWhenNothingIsLeft(delete: Bool) async throws {
        let install = try Install()
        let (deck, _) = try await emptyTheFeed(delete: delete, install)
        deck.startAgain()
        await deck.drainForTests()
        #expect(!deck.isSeenAll)
        #expect(deck.isPoolExhausted)
        #expect(!deck.deck.isEmpty)
        #expect(try install.rows() == 3)
    }

    @Test("Un-keep after everything was kept brings the last page back")
    func unkeepBringsThePageBack() async throws {
        let install = try Install()
        let (deck, third) = try await emptyTheFeed(delete: false, install)
        deck.unlike(assetID: third)
        await deck.drainForTests()
        #expect(deck.isSeenAll)
        #expect(!deck.isPoolExhausted)
    }

    @Test("An access change on the last page shows no empty feed")
    func accessChangeShowsNoEmptyFeed() async throws {
        let install = try Install()
        try install.addRows((0..<60).map { "v\($0)" })
        let deck = install.deck(videos(60))
        await start(deck)
        deck.limitedOverrideForTests = true
        deck.accessChanged()
        #expect(deck.isSeenAll)
        await deck.drainForTests()
        #expect(deck.deck.count == 60)
        #expect(!deck.isSeenAll)
    }

    @Test("The second button of the last page goes to the other mode and counts it", arguments: [
        (Usage.Mode.videos, "seenAllPage.videos.toPhotos", AppMode.photos),
        (Usage.Mode.photos, "seenAllPage.photos.toVideos", AppMode.videos)])
    func lastPageGoesToTheOtherMode(mode: Usage.Mode, key: String, other: AppMode) {
        let before = AppModeStore.shared.mode
        defer { AppModeStore.shared.select(before) }
        AppModeStore.shared.select(mode == .videos ? .videos : .photos)
        func count(_ key: String) -> Int { Usage.shared.current.counts[key] ?? 0 }
        let (taps, switches) = (count(key), count("modeSwitch.endPage"))
        SeenAllPage(mode: mode, onStartAgain: {}).goToOtherMode()
        #expect(AppModeStore.shared.mode == other)
        #expect(count(key) == taps + 1)
        #expect(count("modeSwitch.endPage") == switches + 1)
    }

    @Test("A new feed opens on the last page again, and the page is not counted twice")
    func lastPageIsKeptForANewFeed() async throws {
        func count() -> Int { Usage.shared.current.counts["seenAllPage.videos.reached"] ?? 0 }
        let (deck, person) = await watchedToTheEnd(5, try Install())
        person.go(to: try #require(deck.deck.last))
        #expect(deck.restingPageID == deck.currentEntryID)
        let before = count()
        await person.goToLastPage()
        #expect(deck.restingPageID == DeckViewModel.seenAllPageID)
        deck.lastPageArrived()   // the page of an empty deck, mounted again
        deck.pageBecameCurrent(DeckViewModel.seenAllPageID)
        #expect(count() == before + 1)
        person.go(to: try #require(deck.deck.last))
        #expect(deck.restingPageID == deck.currentEntryID)
    }

    @Test("A page that is alone counts once, also when a new feed leaves it by Start again")
    func lonePageCountsOnceAcrossFeeds() async throws {
        func count() -> Int { Usage.shared.current.counts["seenAllPage.videos.reached"] ?? 0 }
        let install = try Install()
        try install.addRows((0..<5).map { "v\($0)" })
        let deck = install.deck(videos(5))
        await start(deck)
        let trash = TrashService(library: PhotoLibraryService.shared, modelContext: install.context)
        let shrink = ShrinkService(library: PhotoLibraryService.shared)
        func feed() async throws -> HostedFeed {
            try await HostedFeed(FeedView(viewModel: deck, trashService: trash, shrinkService: shrink)
                .modelContainer(install.container))
        }
        let before = count()
        try await feed().close()
        let second = try await feed()
        #expect(count() == before + 1)
        deck.startAgain()
        await deck.drainForTests()
        try await HostedFeed.settle()
        #expect(count() == before + 1)
        try await second.close()
    }

    @Test("The words of the last page are in all languages")
    func pageWordsAreInAllLanguages() throws {
        let words = [
            "You\u{2019}ve scrolled your\nwhole camera roll",
            "wow...I didn\u{2019}t know that was possible.\nstart again from the top\nor switch to photos",
            "wow...I didn\u{2019}t know that was possible.\nstart again from the top\nor switch to videos",
            "Start again", "Go to Photos", "Go to Videos",
        ]
        let languages = Bundle.main.localizations.filter { $0 != "Base" && $0 != "en" }
        #expect(languages.count == 10)
        for language in languages {
            let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try #require(Bundle(path: path))
            for word in words {
                #expect(bundle.localizedString(forKey: word, value: nil, table: nil) != word, "\(language): \(word)")
            }
        }
    }

    @Test("The last page counts when the person gets to it, not when it is mounted")
    func lastPageCountsOnArrival() async throws {
        let key = "seenAllPage.videos.reached"
        func count() -> Int { Usage.shared.current.counts[key] ?? 0 }
        let (deck, person) = await watchedToTheEnd(5, try Install())
        person.go(to: try #require(deck.deck.last))
        var before = count()
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: SeenAllPage(mode: .videos, onStartAgain: {}))
        window.isHidden = false
        try await Task.sleep(nanoseconds: 500_000_000)
        window.isHidden = true
        #expect(count() == before)

        before = count()
        await person.goToLastPage()
        await person.goToLastPage()
        #expect(count() == before + 1)
        person.go(to: try #require(deck.deck.last))
        await person.goToLastPage()
        #expect(count() == before + 2)
    }
}
