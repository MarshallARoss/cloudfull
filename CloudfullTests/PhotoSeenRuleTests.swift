//
//  PhotoSeenRuleTests.swift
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

/// A real feed on screen. `close` and a new one is what a switch of mode does.
@MainActor
struct HostedFeed {
    private let window: UIWindow

    /// `settled: false` returns at once, while the feed still finds its place.
    init(_ feed: some View, settled: Bool = true) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        window = UIWindow(windowScene: scene)
        window.windowLevel = .alert
        window.rootViewController = UIHostingController(rootView: feed)
        window.isHidden = false
        if settled { try await Self.settle() }
    }

    static func settle() async throws { try await Task.sleep(nanoseconds: 1_200_000_000) }

    private func foundScrollView() -> UIScrollView? {
        func find(_ view: UIView) -> UIScrollView? { view as? UIScrollView ?? view.subviews.lazy.compactMap(find).first }
        return find(window)
    }

    private func scrollView() throws -> UIScrollView { try #require(foundScrollView()) }

    /// A swipe right after a new feed has jumped back to the person's place, before it is done with that.
    func swipeDownAtTheJump(_ points: CGFloat) async throws {
        for _ in 0..<1000 where (foundScrollView()?.contentOffset.y ?? 0) < points {
            try await Task.sleep(nanoseconds: 2_000_000)
        }
        let scroll = try scrollView()
        try #require(scroll.contentOffset.y >= points)
        scroll.contentOffset.y += points
        try await Self.settle()
    }

    func scrollUp(_ points: CGFloat) async throws {
        try scrollView().contentOffset.y -= points
        try await Self.settle()
    }

    func scrollToTheEnd() async throws {
        let scroll = try scrollView()
        for _ in 0..<5 {   // a lazy list learns its height as it goes
            scroll.contentOffset.y = scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
            try await Task.sleep(nanoseconds: 300_000_000)
        }
        try await Self.settle()
    }

    func close() async throws {
        window.rootViewController = nil
        window.isHidden = true
        try await Task.sleep(nanoseconds: 300_000_000)
    }
}

/// "Show everything once", Photos. These tests drive a real `PhotoDeck` with a made-up library
/// (`PhotoLibraryPool(testIDs:)`), its own store, resolver and options.
@Suite("PhotoSeenRuleTests", .serialized)
@MainActor
struct PhotoSeenRuleTests {

    // MARK: - Set-up

    private static func ids(_ range: Range<Int>) -> [String] { range.map { "p\($0)" } }

    @MainActor
    final class Install {
        let container: ModelContainer
        let context: ModelContext
        let options: PhotoOptionsStore
        let resolver = AssetKeyResolver()
        let pool: PhotoLibraryPool
        let deck: PhotoDeck
        let defaults: UserDefaults
        private var at: String?

        /// `after`: the next launch of that install.
        init(_ count: Int, limited: Bool = false, after: Install? = nil) throws {
            let schema = Schema([DeckState.self, DeckOrder.self, SeenEntry.self, LikedEntry.self, TrashEntry.self,
                                 PhotoDeckState.self, PhotoSeenEntry.self, PhotoMetaRecord.self])
            container = try after?.container ?? ModelContainer(for: schema, configurations: ModelConfiguration(
                isStoredInMemoryOnly: true, cloudKitDatabase: .none))
            context = ModelContext(container)
            let suite = "PhotoSeenRuleTests.\(UUID().uuidString)"
            defaults = after?.defaults ?? UserDefaults(suiteName: suite)!
            if after == nil { defaults.removePersistentDomain(forName: suite) }
            options = after?.options ?? PhotoOptionsStore(defaults: defaults)
            pool = PhotoLibraryPool(testIDs: PhotoSeenRuleTests.ids(0..<count))
            deck = PhotoDeck(pool: pool, resolver: resolver, optionsStore: options, defaults: defaults)
            deck.limitedOverrideForTests = limited
        }

        /// Rows in the order of `ids`: the first is the oldest. `from` moves them later.
        func addRows(_ ids: [String], from: Int = 0) throws {
            for (i, id) in ids.enumerated() {
                let row = PhotoSeenEntry(assetKey: id)
                row.seenAt = Date(timeIntervalSince1970: Double(from + i))
                context.insert(row)
            }
            try context.save()
        }

        func rows() throws -> Int { try context.fetchCount(FetchDescriptor<PhotoSeenEntry>()) }

        func start() async {
            deck.start(modelContext: context)
            await deck.drainForTests()
        }

        private func next() -> PhotoDeckEntry? {
            guard let at else { return deck.entries.first }
            guard let i = deck.entries.firstIndex(where: { $0.id == at }), deck.entries.indices.contains(i + 1) else { return nil }
            return deck.entries[i + 1]
        }

        /// The half second of one post, on screen.
        func see(_ entry: PhotoDeckEntry) async {
            deck.markSeen(entry)
            await deck.drainForTests()
        }

        func bin(_ entry: PhotoDeckEntry) async {
            resolver.noteQueued(assetKey: entry.assetID, cloudKey: nil)
            deck.removeFromFuture(assetID: entry.assetID, keepingEntryID: entry.id)
            deck.markCollapsed(entry.id, keeping: 0)
            await deck.drainForTests()
        }

        /// A new deck on screen: the person starts at its top.
        func toTop() { at = nil }

        /// Swipes as a person does: each post is on screen long enough to count. `pages: nil` goes to the end.
        @discardableResult
        func watch(_ pages: Int? = nil) async -> [String] { await swipe(pages) { deck.markSeen($0) } }

        /// Swipes on before the half second.
        @discardableResult
        func pass(_ pages: Int? = nil) async -> [String] { await swipe(pages) { _ in } }

        private func swipe(_ pages: Int?, on post: (String) -> Void) async -> [String] {
            var shown: [String] = []
            while shown.count < (pages ?? 3000), let entry = next() {
                at = entry.id
                deck.pageBecameCurrent(entry.id)
                post(entry.assetID)
                shown.append(entry.assetID)
                await deck.drainForTests()
            }
            return shown
        }

        func onTheLastPage() async {
            deck.lastPageIsUp()
            await deck.drainForTests()
        }

        func keep(_ id: String) async {
            resolver.noteLiked(assetKey: id, cloudKey: nil)
            deck.noteKept(assetID: id)
            await deck.drainForTests()
        }
    }

    // MARK: - A new feed after a switch of mode

    private func hosted(_ install: Install) async throws -> HostedFeed {
        let trash = TrashService(library: PhotoLibraryService.shared, modelContext: install.context)
        return try await HostedFeed(PhotoFeedView(trashService: trash, deck: install.deck).modelContainer(install.container))
    }

    @Test("A new feed on the last page knows where it is, and each new photo brings the page back")
    func newFeedOnTheLastPageKeepsThePlace() async throws {
        let install = try Install(32)
        await install.start()
        await install.watch()
        await install.onTheLastPage()
        install.deck.lastPageArrived()
        var feed = try await hosted(install)
        for round in 0..<3 {
            try await feed.close()
            feed = try await hosted(install)
            #expect(install.deck.currentIndex == install.deck.entries.count - 1, "return \(round)")
        }
        for swipe in 0..<3 {
            try await feed.scrollUp(560)
            #expect(install.deck.currentIndex >= install.deck.entries.count - 2 - swipe, "swipe up \(swipe)")
        }
        try await feed.scrollToTheEnd()
        for n in 0..<2 {
            await install.pool.setTestIDs(Self.ids(0..<32) + (0...n).map { "n\($0)" })
            install.deck.refreshPoolAfterExternalChange()
            await install.deck.drainForTests()
            try await HostedFeed.settle()
            let new = try #require(install.deck.entries.last)
            #expect(new.assetID == "n\(n)")
            await install.see(new)
            try await feed.scrollToTheEnd()
            await install.deck.drainForTests()
            #expect(install.deck.currentIndex == install.deck.entries.count - 1, "new photo \(n)")
            #expect(install.deck.isSeenAll, "new photo \(n)")
            #expect(install.deck.isOnLastPage, "new photo \(n)")
        }
        try await feed.close()
    }

    @Test("A new feed in the middle of the photos opens on the same post")
    func newFeedInTheMiddleKeepsThePlace() async throws {
        let install = try Install(100)
        await install.start()
        await install.watch(15)
        let current = install.deck.currentEntryID
        for round in 0..<3 {
            let feed = try await hosted(install)
            #expect(install.deck.currentEntryID == current, "return \(round)")
            try await feed.close()
        }
    }

    @Test("A swipe while a new feed still finds its place counts")
    func swipeDuringTheRestoreCounts() async throws {
        let install = try Install(100)
        await install.start()
        await install.watch(15)
        let before = install.deck.currentIndex
        let trash = TrashService(library: PhotoLibraryService.shared, modelContext: install.context)
        let feed = try await HostedFeed(PhotoFeedView(trashService: trash, deck: install.deck)
            .modelContainer(install.container), settled: false)
        try await feed.swipeDownAtTheJump(600)
        #expect(install.deck.currentIndex > before)
        try await feed.close()
    }

    // MARK: - The seen record

    @Test("The first window holds no seen photo")
    func firstPhotoWindowSkipsSeen() async throws {
        let install = try Install(100)
        try install.addRows(Self.ids(0..<40))
        await install.start()
        #expect(install.deck.entries.count == 60)
        #expect(Set(install.deck.entries.map(\.assetID)).isDisjoint(with: Self.ids(0..<40)))
    }

    @Test("Rows of deleted photos do not end the round early")
    func photoRoundCountsOnlyWhatIsLeft() async throws {
        let install = try Install(1000)
        try install.addRows((0..<500).map { "gone\($0)" })
        await install.start()
        let shown = await install.watch()
        #expect(shown.count == 1000)
        #expect(Set(shown).count == 1000)
        #expect(install.deck.isSeenAll)
    }

    @Test("The last page comes after the last photo", arguments: [1, 5, 60, 1000])
    func lastPageComesAfterTheLastPhoto(count: Int) async throws {
        let install = try Install(count)
        await install.start()
        let shown = await install.watch()
        await install.onTheLastPage()
        #expect(shown.count == count)
        #expect(Set(shown).count == count)
        #expect(install.deck.isSeenAll)
        #expect(install.deck.entries.last?.assetID == shown.last)
        #expect(try install.rows() == count)
    }

    @Test("A date sort saves what was seen")
    func dateSortSavesSeenPhotos() async throws {
        let install = try Install(100)
        await install.start()
        install.options.setSort(.dateNewest)
        install.deck.apply(options: install.options.options)
        await install.deck.drainForTests()
        let watched = await install.watch(10)
        install.options.setSort(.random)
        install.deck.apply(options: install.options.options)
        await install.deck.drainForTests()
        #expect(install.deck.entries.count == 60)
        #expect(Set(install.deck.entries.map(\.assetID)).isDisjoint(with: watched))
        #expect(try install.rows() == 10)
    }

    @Test("A fully seen filter plays again without repeats")
    func photoFilterReplayHasNoRepeats() async throws {
        let install = try Install(100)
        try install.addRows(Self.ids(0..<100))
        install.options.toggleFavoritesOnly()
        await install.start()
        let shown = await install.watch(100)
        #expect(Set(shown).count == 100)
        #expect(!install.deck.isSeenAll)
        // A replay writes a photo's row again, as before: count the photos.
        let keys = try install.context.fetch(FetchDescriptor<PhotoSeenEntry>()).map(\.assetKey)
        #expect(Set(keys).count == 100)
    }

    // MARK: - Passed too fast

    @Test("A fast passed photo comes back once")
    func fastPassedPhotoComesBackOnce() async throws {
        let install = try Install(5)
        await install.start()
        var shown = await install.pass()
        for _ in 0..<10 {
            await install.onTheLastPage()
            shown += await install.pass()
        }
        #expect(install.deck.isSeenAll)
        #expect(Dictionary(grouping: shown, by: { $0 }).values.allSatisfy { $0.count <= 2 })
        #expect(Set(shown).count == 5)
        #expect(try install.rows() == 5)
    }

    @Test("The last photo, flicked past, comes back once")
    func lastPhotoFlickedPastComesBackOnce() async throws {
        let install = try Install(5)
        await install.start()
        await install.watch(4)
        let last = await install.pass(1)
        await install.onTheLastPage()
        #expect(install.deck.entries.count == 6)
        #expect(install.deck.entries.last?.assetID == last.first)
        #expect(!install.deck.isSeenAll)

        await install.pass(1)
        await install.onTheLastPage()
        #expect(install.deck.entries.count == 6)
        #expect(try install.rows() == 5)
        #expect(install.deck.isSeenAll)
    }

    @Test("A photo taken during the round comes before the last page")
    func photoTakenDuringTheRoundComesBeforeThePage() async throws {
        let install = try Install(5)
        await install.start()
        var shown = await install.watch(3)
        await install.pool.setTestIDs(Self.ids(0..<6))
        shown += await install.watch()
        #expect(shown.count == 6)
        #expect(Set(shown).count == 6)
        #expect(install.deck.isSeenAll)
    }

    @Test("A held back photo keeps its extra turn")
    func heldBackPhotoKeepsItsExtraTurn() async {
        let pool = PhotoLibraryPool(testIDs: Self.ids(0..<4))
        await pool.startDeal(holdingBack: ["p2", "p3"])
        func sample() async -> Set<String> { Set(await pool.sample(need: 10, seed: 1).items.map(\.id)) }
        #expect(await sample() == ["p0", "p1"])
        await pool.noteSeen("p0")
        await pool.noteSeen("p1")
        #expect(await pool.giveUnseenAnotherTurn(except: []).isEmpty)
        #expect(await sample() == ["p2", "p3"])
        #expect(await pool.giveUnseenAnotherTurn(except: []).isEmpty)
        #expect(await sample() == ["p2", "p3"])
        #expect(Set(await pool.giveUnseenAnotherTurn(except: [])) == ["p2", "p3"])
    }

    @Test("Deleted posts below do not keep the last page away")
    func deletedPostsDoNotCount() async throws {
        let install = try Install(5)
        await install.start()
        await install.watch(2)
        let third = install.deck.entries[2]
        install.deck.pageBecameCurrent(third.id)
        await install.deck.drainForTests()
        #expect(!install.deck.isSeenAll)
        for entry in [install.deck.entries[4], install.deck.entries[3]] {
            install.resolver.noteQueued(assetKey: entry.assetID, cloudKey: nil)
            install.deck.removeFromFuture(assetID: entry.assetID, keepingEntryID: entry.id)
            install.deck.markCollapsed(entry.id, keeping: 0)
        }
        install.deck.markSeen(third.assetID)
        install.deck.pageBecameCurrent(third.id)
        await install.deck.drainForTests()
        #expect(install.deck.isSeenAll)
    }

    @Test("Limited access skips seen photos after a launch, and has no last page")
    func limitedPhotosSkipSeenAfterLaunch() async throws {
        let install = try Install(10, limited: true)
        try install.addRows(Self.ids(0..<4))
        await install.start()
        #expect(install.deck.entries.count == 6)
        await install.watch()
        #expect(install.deck.entries.count == 6)
        #expect(install.deck.isLimitedEnd)
        #expect(!install.deck.isSeenAll)
    }

    @Test("The search of the whole pool finds the last photo")
    func bigPoolFindsTheLastPhoto() async {
        let all = Self.ids(0..<20_000)
        let pool = PhotoLibraryPool(testIDs: all)
        await pool.seedConsumed(Set(all).subtracting(["p12345"]))
        var missed: UInt64?
        for seed in UInt64(0)..<50 where missed == nil {
            if await pool.sample(need: 60, seed: seed).items.isEmpty { missed = seed }
            await pool.startDeal(holdingBack: [])
        }
        guard let missed else { Issue.record("the capped search found the photo with every seed"); return }
        #expect(await pool.sample(need: 60, sweepAll: true, seed: missed).items.map(\.id) == ["p12345"])
    }

    // MARK: - Start again and the last page

    @Test("After Start again, a pull to refresh and a new launch keep the same photos back")
    func heldBackPhotosStayHeld() async throws {
        let install = try Install(100)
        try install.addRows(Self.ids(0..<100))   // the newest 50 are p50 to p99
        await install.start()
        await install.onTheLastPage()
        install.deck.startAgain()
        await install.deck.drainForTests()
        await install.deck.refresh()
        #expect(install.deck.entries.count == 50)
        #expect(Set(install.deck.entries.map(\.assetID)) == Set(Self.ids(0..<50)))
        let next = try Install(100, after: install)
        await next.start()
        #expect(Set(next.deck.entries.map(\.assetID)) == Set(Self.ids(0..<50)))
        // The end of the round lets them go.
        let shown = await next.watch()
        #expect(Set(shown).count == 100)
    }

    @Test("Everything binned, one photo restored: the feed deals again")
    func restoredPhotoEndsTheBlackFeed() async throws {
        let install = try Install(3)
        await install.start()
        for entry in install.deck.entries { await install.bin(entry) }
        #expect(install.deck.poolCount == 0)
        let id = try #require(install.deck.entries.first?.assetID)
        install.resolver.noteUnqueued(assetKey: id, cloudKey: nil)
        install.deck.refreshPoolAfterExternalChange()
        await install.deck.drainForTests()
        #expect(install.deck.entries.contains { install.deck.collapsedHeights[$0.id] == nil && $0.assetID == id }
                || install.deck.isSeenAll && install.deck.entries.isEmpty)
    }

    @Test("The half second does not run behind a sheet of the photo feed")
    func halfSecondWaitsForTheSheet() async throws {
        FeedHold.isPhotoSheetUp = true
        defer { FeedHold.isPhotoSheetUp = false }
        var done = false
        let wait = Task { @MainActor in done = await FeedHold.halfSecondInView() }
        try await Task.sleep(for: .milliseconds(700))
        #expect(!done)
        FeedHold.isPhotoSheetUp = false
        await wait.value
        #expect(done)
    }

    @Test("The last page of the photos counts once, until the person leaves it")
    func photoLastPageCountsOnce() async throws {
        let key = "seenAllPage.photos.reached"
        func count() -> Int { Usage.shared.current.counts[key] ?? 0 }
        let install = try Install(3)
        await install.start()
        await install.watch()
        await install.onTheLastPage()
        #expect(install.deck.isSeenAll)
        let before = count()
        install.deck.lastPageArrived()
        install.deck.lastPageArrived()
        #expect(count() == before + 1 && install.deck.isOnLastPage)
        install.deck.lastPageLeft()
        install.deck.lastPageArrived()
        #expect(count() == before + 2)
    }

    @Test("Start again keeps the recently seen photos for the end")
    func photoStartAgainKeepsRecentOnesAway() async throws {
        let install = try Install(100)
        try install.addRows(Self.ids(0..<100))
        try install.addRows((0..<600).map { "gone\($0)" }, from: 1000)
        await install.start()
        #expect(install.deck.isSeenAll)
        let key = "seenAllPage.photos.startAgain"
        let before = Usage.shared.current.counts[key] ?? 0
        install.deck.startAgain()
        install.deck.startAgain()
        await install.deck.drainForTests()
        #expect(Usage.shared.current.counts[key] == before + 1)
        #expect(install.deck.entries.count == 50)
        #expect(Set(install.deck.entries.map(\.assetID)) == Set(Self.ids(0..<50)))
        #expect(try install.rows() == 0)
        let shown = await install.watch()
        #expect(shown.count == 100)
        #expect(Set(shown).count == 100)
        #expect(install.deck.isSeenAll)
    }

    @Test("A new photo shows, with the last page below it")
    func newPhotoTakesThePageAway() async throws {
        let install = try Install(5)
        try install.addRows(Self.ids(0..<5))
        await install.start()
        #expect(install.deck.isSeenAll)
        await install.pool.setTestIDs(Self.ids(0..<6))
        install.deck.refreshPoolAfterExternalChange()
        await install.deck.drainForTests()
        #expect(install.deck.entries.map(\.assetID) == ["p5"])
        #expect(install.deck.isSeenAll)
    }

    @Test("Everything kept: no last page")
    func noPageWhenNoPhotoIsLeft() async throws {
        let install = try Install(3)
        await install.start()
        for turn in 0..<3 {
            let shown = await install.watch(1)
            if turn == 2 { #expect(install.deck.isSeenAll) }
            await install.keep(shown[0])
        }
        #expect(!install.deck.isSeenAll)
        install.deck.startAgain()
        await install.deck.drainForTests()
        #expect(try install.rows() == 3)
        #expect(install.deck.entries.count == 3)
    }

    @Test("An emptied filter shows no last page")
    func noPhotoPageInAnEmptyFilter() async throws {
        let install = try Install(5)
        try install.addRows(Self.ids(0..<5))
        await install.start()
        #expect(install.deck.isSeenAll)
        await install.pool.setTestIDs([])
        install.deck.refreshPoolAfterExternalChange()
        install.options.toggleFavoritesOnly()
        install.deck.apply(options: install.options.options)
        await install.deck.drainForTests()
        #expect(install.deck.entries.isEmpty)
        #expect(!install.deck.isSeenAll)
    }

    // MARK: - Review repairs

    @Test("A filter plays again when more photos are kept outside it than it matches")
    func filterEndIgnoresPhotosKeptOutsideIt() async throws {
        let install = try Install(30)
        try install.addRows(Self.ids(0..<10))
        await install.start()
        for id in Self.ids(10..<22) { await install.keep(id) }
        await install.pool.setTestIDs(Self.ids(0..<10))   // what the filter matches
        install.options.toggleFavoritesOnly()
        install.deck.apply(options: install.options.options)
        await install.deck.drainForTests()
        #expect(Set(install.deck.entries.map(\.assetID)) == Set(Self.ids(0..<10)))
    }

    @Test("Limited access keeps its end card after a library change, with everything kept or binned")
    func limitedEndStaysWhenEverythingIsKeptOrBinned() async throws {
        let install = try Install(5, limited: true)
        await install.start()
        await install.watch()
        #expect(install.deck.isLimitedEnd)
        for entry in install.deck.entries.prefix(3) { await install.bin(entry) }
        for entry in install.deck.entries.suffix(2) { await install.keep(entry.assetID) }
        await install.pool.setTestIDs(install.deck.entries.suffix(2).map(\.assetID))   // the bin is emptied
        install.deck.refreshAfterLimitedChange()
        await install.deck.drainForTests()
        #expect(install.deck.isLimitedEnd)
    }

    @Test("One new photo after a launch on the last page brings the page back")
    func onePhotoAfterTheLastPageHasThePageBelowIt() async throws {
        let install = try Install(5)
        try install.addRows(Self.ids(0..<5))
        await install.start()
        await install.pool.setTestIDs(Self.ids(0..<6))
        install.deck.refreshPoolAfterExternalChange()
        await install.deck.drainForTests()
        // The first post of a deck never calls `pageBecameCurrent` in the view.
        await install.see(try #require(install.deck.entries.first))
        #expect(install.deck.entries.map(\.assetID) == ["p5"])
        #expect(install.deck.isSeenAll)
    }

    @Test("A flung past photo that is watched on the way back does not wait again below")
    func watchedOnTheWayBackLosesItsExtraTurn() async throws {
        let install = try Install(30)
        await install.start()
        await install.pass(30)
        #expect(install.deck.entries.count > 30)
        let back = Array(install.deck.entries.prefix(9))
        for entry in back {
            install.deck.pageBecameCurrent(entry.id)
            await install.see(entry)
        }
        let below = install.deck.entries.dropFirst(9).map(\.assetID)
        #expect(Set(below).isDisjoint(with: back.map(\.assetID)))
        await install.watch()
        await install.onTheLastPage()
        #expect(install.deck.isSeenAll)
    }

    @Test("The post above the current one loses its extra turn too")
    func postAboveLosesItsExtraTurn() async throws {
        let install = try Install(5)
        await install.start()
        await install.pass(4)
        let above = install.deck.entries[2]
        #expect(install.deck.entries.dropFirst(4).contains { $0.assetID == above.assetID })
        await install.see(above)
        #expect(!install.deck.entries.dropFirst(3).contains { $0.assetID == above.assetID })
    }

    @Test("Two short posts on one screen both count as seen")
    func bothShortPostsOnAScreenCount() {
        // 402 x 778 viewport, two 16:9 photos: posts of 394 pt at 33 and 427, the picture 44 pt down and 226 pt high.
        let posts = ["first": CGRect(x: 0, y: 33, width: 402, height: 394),
                     "second": CGRect(x: 0, y: 427, width: 402, height: 394)]
        #expect(!PhotoFeedView.centerBandMembership(frames: posts, viewportHeight: 778).contains("second"))
        for post in posts.values {
            let picture = CGRect(x: 0, y: post.minY + 44, width: 402, height: 226)
            #expect(PhotoPostView.isMostlyVisible(picture, in: 56...778))
        }
        #expect(!PhotoPostView.isMostlyVisible(CGRect(x: 0, y: 700, width: 402, height: 226), in: 56...778))
        #expect(!PhotoPostView.isMostlyVisible(CGRect(x: 0, y: -100, width: 402, height: 226), in: 56...778))
    }

    @Test("A photo binned before its half second and restored takes the last page away")
    func restoredLastPhotoTakesThePageAway() async throws {
        let install = try Install(5)
        await install.start()
        await install.watch(4)
        let last = install.deck.entries[4]
        install.deck.pageBecameCurrent(last.id)
        await install.bin(last)
        await install.onTheLastPage()
        #expect(install.deck.isSeenAll)
        install.resolver.noteUnqueued(assetKey: last.assetID, cloudKey: nil)
        install.deck.refreshPoolAfterExternalChange()
        await install.deck.drainForTests()
        #expect(!install.deck.isSeenAll)
        #expect(install.deck.entries.last?.assetID == last.assetID)
        #expect(install.deck.entries.count == 6)
    }

    @Test("A date sort writes one row for each photo, over two launches")
    func dateSortWritesOneRowForEachPhoto() async throws {
        let first = try Install(20)
        first.options.setSort(.dateNewest)
        await first.start()
        #expect(await first.watch().count == 20)
        let second = try Install(20, after: first)
        await second.start()
        #expect(await second.watch().count == 20)
        #expect(try second.rows() == 20)
    }

    @Test("Start again holds back different photos, not rows")
    func startAgainHoldsBackDifferentPhotos() async throws {
        let install = try Install(100)
        try install.addRows(Self.ids(0..<100))
        for turn in 1...10 { try install.addRows(Self.ids(90..<100), from: turn * 1000) }
        await install.start()
        install.deck.startAgain()
        await install.deck.drainForTests()
        #expect(Set(install.deck.entries.map(\.assetID)) == Set(Self.ids(0..<50)))
    }
}
