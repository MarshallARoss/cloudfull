//
//  ReferralPriceTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import StoreKit
import SwiftData
import SwiftUI
import UIKit
import Foundation
@testable import Cloudfull

/// "Give a month, get a month" on the price screen, in the code box and in Settings: the pure rules.
@Suite("ReferralPriceTests", .serialized)
@MainActor
struct ReferralPriceTests {

    private let wide: CGFloat = 402 - 2 * PaywallMetrics.sideInset
    private let narrow: CGFloat = 375 - 2 * PaywallMetrics.sideInset

    private static let states: [ReferralPriceState] = [
        .normal, .codeAdded, .friendPaid(friends: 1, months: 1), .friendPaid(friends: 3, months: 3)
    ]

    @Test("The two cards stand side by side at 402 and 375, and stack at the accessibility sizes")
    func cardsSideBySide() {
        for state in Self.states {
            let texts = PaywallCodeCards.texts(for: state)
            #expect(!CodeCardsFit.stacks(texts, column: wide, typeSize: .large), "\(state) at 402")
            #expect(!CodeCardsFit.stacks(texts, column: narrow, typeSize: .large), "\(state) at 375")
            #expect(CodeCardsFit.stacks(texts, column: wide, typeSize: .accessibility1))
            #expect(CodeCardsFit.stacks(texts, column: narrow, typeSize: .accessibility5))
        }
    }

    @Test("A word that does not fit at 90 percent stacks the cards")
    func cardsStackWhenTooLong() {
        let fits = CodeCardsFit.Texts(lines: ["Short"], rows: ["Short"])
        let long = CodeCardsFit.Texts(lines: [String(repeating: "Lange ", count: 8)], rows: ["Short"])
        #expect(!CodeCardsFit.stacks(fits, column: narrow, typeSize: .large))
        #expect(CodeCardsFit.stacks(long, column: narrow, typeSize: .large))
    }

    @Test("The forced lines join with a space, and with none between Chinese or Japanese characters")
    func joined() {
        #expect(PaywallCardText.joined("Questions about\nCloudfull or pricing?") == "Questions about Cloudfull or pricing?")
        #expect(PaywallCardText.joined("关于价格\n有问题？") == "关于价格有问题？")
        #expect(PaywallCardText.joined("가격이\n궁금해요?") == "가격이 궁금해요?")
        #expect(PaywallCardText.joined("One line") == "One line")
    }

    @Test("A late answer is taken only when it is new and no purchase runs")
    func lateAnswer() {
        let off = PaywallReferral()
        let added = PaywallReferral(on: true, state: .codeAdded)
        #expect(PaywallReferral.change(shown: off, live: added, purchaseRunning: false) == added)
        #expect(PaywallReferral.change(shown: off, live: added, purchaseRunning: true) == nil)
        #expect(PaywallReferral.change(shown: added, live: added, purchaseRunning: false) == nil)
    }

    @Test("With the switch off the screen takes nothing of the friend feature")
    func switchOff() async {
        let harness = ReferralHarness()
        harness.server.configData = Data(#"{"referral":false,"trialCode":false}"#.utf8)
        let store = await harness.ready()
        #expect(PaywallReferral(store) == PaywallReferral())
        #expect(FriendsSection(store: store, open: { _ in }).rows.isEmpty)
    }

    @Test("Settings rows: a paid monthly sees the gift row, a person with no plan the code row")
    func friendsRows() async {
        let paid = ReferralHarness()
        paid.money.referralPerson = ReferralPerson(access: FakeReferralMoney.paid, everPaid: true)
        let sharer = await paid.ready()
        let sharerRows = FriendsSection(store: sharer, open: { _ in }).rows
        #expect(sharerRows.gift && !sharerRows.code && sharerRows.ready == nil && sharerRows.push == nil)

        let none = ReferralHarness()
        let friend = await none.ready()
        let friendRows = FriendsSection(store: friend, open: { _ in }).rows
        #expect(friendRows.code && !friendRows.gift)
    }

    @Test("Paste: a link or a message gives its code, other text stays, in upper case")
    func pasteText() {
        #expect(CodeSheet.boxText(forPasted: "https://get.cloudfull.app/f/K7MWP4XR") == "K7MWP4XR")
        #expect(CodeSheet.boxText(forPasted: " k7mwp4xr\n") == "K7MWP4XR")
        #expect(CodeSheet.boxText(forPasted: "hello") == "HELLO")
        #expect(CodeSheet.upperCased("abç1") == "ABç1")
    }

    @Test("The DEBUG screens of the price screen, the code box and Settings exist")
    func debugScreens() {
        for screen in [1, 4, 6, 14, 15, 19, 21, 24, 25, 26, 27, 31, 38, 44, 115] {
            #expect(ReferralDebugPrice.view(for: screen) != nil, "\(screen)")
        }
        #expect(ReferralDebugPrice.view(for: 2) == nil)
    }
}

// MARK: - The price screen with real plans

/// Part of `EntitlementsStoreKitTests`, for its one simulated StoreKit store.
extension EntitlementsStoreKitTests {

    private func referralHasScrollView(_ view: UIView) -> Bool {
        if view is UIScrollView { return true }
        return view.subviews.contains { referralHasScrollView($0) }
    }

    /// A never-paid person with the numbers screen's saving band. `top` and `bottom`: the safe area of the
    /// phone of that size.
    private func referralScrolls(_ referral: PaywallReferral, size: CGSize, top: CGFloat, bottom: CGFloat,
                                 typeSize: DynamicTypeSize = .large) async -> Bool {
        let entitlements = await referralShotEntitlements()
        let host = UIHostingController(rootView: PaywallView(source: .onboardingEnd, entitlements: entitlements,
                                                            preview: referral)
            .safeAreaPadding(.top, top)
            .safeAreaPadding(.bottom, bottom)
            .ignoresSafeArea()
            .environment(\.dynamicTypeSize, typeSize))
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else {
            return true
        }
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = host
        window.makeKeyAndVisible()
        for _ in 0..<10 {
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        let result = referralHasScrollView(host.view)
        window.isHidden = true
        return result
    }

    @Test("Referral: the price screen with two cards does not scroll at 402 x 874 and 375 x 667")
    func referralPriceScreenDoesNotScroll() async {
        defer { tearDown() }
        for state in [ReferralPriceState.normal, .codeAdded, .friendPaid(friends: 1, months: 1),
                      .friendPaid(friends: 3, months: 3)] {
            let referral = PaywallReferral(on: true, state: state)
            #expect(await referralScrolls(referral, size: CGSize(width: 402, height: 874), top: 59, bottom: 34) == false,
                    "\(state) at 402 x 874")
            #expect(await referralScrolls(referral, size: CGSize(width: 375, height: 667), top: 20, bottom: 0) == false,
                    "\(state) at 375 x 667")
        }
    }

    @Test("Referral: at the largest text size the price screen with two cards scrolls")
    func referralPriceScreenScrollsAtHugeText() async {
        defer { tearDown() }
        #expect(await referralScrolls(PaywallReferral(on: true), size: CGSize(width: 375, height: 667),
                                      top: 20, bottom: 0, typeSize: .accessibility5))
    }

    // MARK: Pictures (only with CLOUDFULL_SHOTS_DIR)

    private static var referralShots: URL? {
        guard let path = ProcessInfo.processInfo.environment["CLOUDFULL_SHOTS_DIR"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Draws `view` over the whole screen of this simulator and writes `name-<width>x<height>.png`.
    private func referralShoot(_ name: String, typeSize: DynamicTypeSize = .large, settle: Double = 2,
                               style: UIUserInterfaceStyle = .light, @ViewBuilder _ view: () -> some View) async {
        guard let directory = Self.referralShots,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
        else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bounds = scene.screen.bounds
        let host = UIHostingController(rootView: view().environment(\.dynamicTypeSize, typeSize))
        host.traitOverrides.preferredContentSizeCategory = UIContentSizeCategory(typeSize)
        host.traitOverrides.userInterfaceStyle = style
        let window = UIWindow(windowScene: scene)
        window.frame = bounds
        window.rootViewController = host
        window.makeKeyAndVisible()
        try? await Task.sleep(for: .seconds(settle))
        window.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            window.drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
        let file = "\(name)-\(Int(bounds.width))x\(Int(bounds.height)).png"
        try? image.pngData()?.write(to: directory.appendingPathComponent(file))
        host.dismiss(animated: false)
        window.isHidden = true
        window.rootViewController = nil
        try? await Task.sleep(for: .milliseconds(200))
    }

    /// Fresh saved values, so no earlier test's purchase takes the free trial away. "$24" is what the numbers
    /// screen leaves for the price screen it raises.
    private func referralShotEntitlements() async -> Entitlements {
        let entitlements = Entitlements(source: FakeStoreFactsSource(),
                                        defaults: ReferralHarness.throwaway("price"))
        await entitlements.refresh()
        entitlements.savingBand = "$24"
        return entitlements
    }

    @Test("Referral shots: the price screen")
    func referralPriceShots() async {
        defer { tearDown() }
        guard Self.referralShots != nil else { return }
        let entitlements = await referralShotEntitlements()
        let states: [(String, PaywallReferral)] = [
            ("off", PaywallReferral()),
            ("01", PaywallReferral(on: true)),
            ("15", PaywallReferral(on: true, state: .friendPaid(friends: 1, months: 1))),
            ("19", PaywallReferral(on: true, state: .codeAdded)),
            ("N7", PaywallReferral(on: true, state: .friendPaid(friends: 3, months: 3)))
        ]
        for (name, referral) in states {
            await referralShoot("price-\(name)") {
                PaywallView(source: .onboardingEnd, entitlements: entitlements, preview: referral)
            }
        }
        for (name, referral) in states where name == "01" || name == "19" {
            for (label, typeSize) in [("ax1", DynamicTypeSize.accessibility1), ("ax5", .accessibility5)] {
                await referralShoot("price-\(name)-\(label)", typeSize: typeSize) {
                    PaywallView(source: .onboardingEnd, entitlements: entitlements, preview: referral)
                }
            }
        }
    }

    @Test("Referral shots: the code box")
    func referralCodeShots() async {
        defer { tearDown() }
        guard Self.referralShots != nil else { return }
        let entitlements = await referralShotEntitlements()
        UIPasteboard.general.string = "K7MWP4XR"
        let boxes: [(String, String, String?)] = [
            ("21", "", nil),
            ("24", "K7MWP4XQ", ReferralCopy.CodeBox.notFound),
            ("25", "TFAKECDE", ReferralCopy.CodeBox.ownCode),
            ("26", "K7MWP4XR", ReferralCopy.CodeBox.newPeopleOnly),
            ("27", "K7MWP4XR", ReferralCopy.CodeBox.offline),
            ("N8", "K7MWP4XR", ReferralCopy.CodeBox.serverProblem),
            ("N9", "K7MWP4XR", ReferralCopy.CodeBox.readyAfterFreeWeek)
        ]
        for (name, code, error) in boxes {
            await referralShoot("code-\(name)") {
                PaywallView(source: .onboardingEnd, entitlements: entitlements, preview: PaywallReferral(on: true))
                    .sheet(isPresented: .constant(true)) {
                        CodeSheet(request: CodeBoxRequest(code: code), error: error, isPreview: true)
                    }
            }
        }
        await referralShoot("code-21-ax5", typeSize: .accessibility5) {
            Color.white.sheet(isPresented: .constant(true)) {
                CodeSheet(isPreview: true).environment(\.dynamicTypeSize, .accessibility5)
            }
        }
    }

    @Test("Referral shots: Settings")
    func referralSettingsShots() async throws {
        defer { tearDown() }
        guard Self.referralShots != nil else { return }
        let schema = Schema([DeckState.self, DeckOrder.self, SeenEntry.self, LikedEntry.self, TrashEntry.self,
                             PhotoDeckState.self, PhotoSeenEntry.self, PhotoMetaRecord.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let trash = TrashService(library: .shared, modelContext: ModelContext(container))

        func shot(_ name: String, _ store: ReferralStore) async {
            // Both looks: the drawings show Settings on a dark phone.
            for (suffix, style) in [("", UIUserInterfaceStyle.light), ("-dark", .dark)] {
                await referralShoot("settings-\(name)\(suffix)", style: style) {
                    SettingsView(trashService: trash, referral: store).modelContainer(container)
                }
            }
        }

        let sharer = ReferralHarness()
        sharer.money.referralPerson = ReferralPerson(access: FakeReferralMoney.paid, everPaid: true)
        await shot("08", await sharer.ready())

        let none = ReferralHarness()
        await shot("14", await none.ready())

        let ready = ReferralHarness()
        ready.money.referralPerson = ReferralPerson(access: FakeReferralMoney.paid, everPaid: true)
        ready.defaults.set("TSHARERA", forKey: ReferralStore.Key.code)
        ready.defaults.set(0, forKey: ReferralStore.Key.seenPaid)
        ready.server.state = ready.sharer(paid: 1, friends: 1, status: .ready, months: 1)
        await shot("31", await ready.ready())

        let week = ReferralHarness()
        week.money.referralPerson = ReferralPerson(access: FakeReferralMoney.trial())
        await shot("38", await week.ready())

        let asked = ReferralHarness()
        asked.money.referralPerson = ReferralPerson(access: FakeReferralMoney.paid, everPaid: true)
        let askedStore = await asked.ready()
        await askedStore.answerPushQuestion(yes: true)
        await shot("44", askedStore)
        asked.push.status = .denied
        await askedStore.friendsSectionAppeared()
        await shot("44-denied", askedStore)
    }

    @Test("Referral shots: the two cards in every language")
    func referralCardShots() async {
        defer { tearDown() }
        guard Self.referralShots != nil else { return }
        let halves = [["en", "de", "es", "es-419", "fr", "it"], ["ja", "ko", "pt-BR", "zh-Hans", "zh-Hant"]]
        for state in [ReferralPriceState.normal, .codeAdded, .friendPaid(friends: 3, months: 3)] {
            let name: String
            switch state {
            case .normal: name = "normal"
            case .codeAdded: name = "added"
            case .friendPaid: name = "paid"
            }
            for (part, languages) in halves.enumerated() {
                await referralShoot("cards-\(name)-\(part + 1)") {
                    ReferralCardsSheet(state: state, languages: languages)
                }
            }
        }
    }
}

/// The two cards of every language on the sky, one under the other. The words come from each language's own
/// table, so one test run draws them all.
private struct ReferralCardsSheet: View {
    let state: ReferralPriceState
    let languages: [String]

    var body: some View {
        GeometryReader { proxy in
            let column = proxy.size.width - 2 * PaywallMetrics.sideInset
            VStack(spacing: 2) {
                ForEach(languages, id: \.self) { language in
                    row(language, column: column)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .background(OnboardingStyle.sky)
        .ignoresSafeArea()
    }

    private func text(_ key: String, _ language: String) -> String {
        guard let path = Bundle.main.path(forResource: language, ofType: "lproj"), let bundle = Bundle(path: path)
        else { return key }
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }

    private func words(_ language: String) -> (String, String, String, String) {
        let left = (text("Questions about\nCloudfull or pricing?", language), text("Message me", language))
        switch state {
        case .normal:
            return (left.0, left.1, text("Got a link or code?\nUse it here.", language), text("Enter code", language))
        case .codeAdded:
            return (left.0, left.1, text("Your free month\nis ready to use.", language), text("Code added", language))
        case .friendPaid:
            let card = String(format: text("%lld friends paid!\nYour %lld months are free.", language), 3, 3)
            return (left.0, left.1, card, text("Months added", language))
        }
    }

    private func row(_ language: String, column: CGFloat) -> some View {
        let (question, message, other, action) = words(language)
        let texts = CodeCardsFit.Texts(
            lines: [question, other].flatMap { $0.components(separatedBy: "\n") }, rows: [message, action])
        let stacks = CodeCardsFit.stacks(texts, column: column, typeSize: .large)
        return VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: "\(language)  \(Int(CodeCardsFit.needed(texts, typeSize: .large)))/\(Int(CodeCardsFit.textWidth(column: column)))\(stacks ? "  stacked" : "")")
                .font(.system(size: 8))
            CodeCardsLayout(texts: texts, typeSize: .large) {
                PaywallSmallCard(question: question) { PaywallCardRow(symbol: "envelope.fill", title: message) }
                PaywallSmallCard(question: other) {
                    PaywallCardRow(symbol: state == .normal ? "link" : "checkmark.circle.fill", title: action)
                }
            }
            .frame(width: column)
        }
    }
}
