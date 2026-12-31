//
//  InstallKindTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// Holds the written facts, as `Usage` does, without StoreKit or a real defaults store.
private final class FactBox {
    var facts: [String: String] = [:]
    var writes = 0
}

@Suite("InstallKindTests")
struct InstallKindTests {

    private let installed = Date(timeIntervalSince1970: 1_800_000_000)

    private func facts(_ environment: StoreEnvironment = .production, verified: Bool = true,
                       purchased: Date?) -> AppTransactionFacts {
        AppTransactionFacts(environment: environment, originalAppVersion: "1",
                            originalPurchaseDate: purchased, isVerified: verified)
    }

    private func word(_ f: AppTransactionFacts) -> String? {
        InstallKind.word(for: f, installedAt: installed)
    }

    private func note(_ f: AppTransactionFacts, box: FactBox, firstLaunch: Date?, folder: Date?) {
        InstallKind.note(f, firstLaunch: firstLaunch, folderCreated: folder,
                         existing: { box.facts[$0] },
                         write: { box.facts[$0] = $1; box.writes += 1 })
    }

    @Test("Same minute is new")
    func sameMinute() {
        #expect(word(facts(purchased: installed.addingTimeInterval(-30))) == "new")
    }

    @Test("59 minutes before the install is still new")
    func fiftyNineMinutes() {
        #expect(word(facts(purchased: installed.addingTimeInterval(-59 * 60))) == "new")
    }

    @Test("Opened 5 days after the download is new, by the folder date")
    func openedDaysLater() {
        let download = installed
        let firstLaunch = installed.addingTimeInterval(5 * 86_400)
        let box = FactBox()
        note(facts(purchased: download), box: box, firstLaunch: firstLaunch, folder: download)
        #expect(box.facts[InstallKind.key] == "new")
    }

    @Test("61 minutes before the install is back")
    func sixtyOneMinutes() {
        #expect(word(facts(purchased: installed.addingTimeInterval(-61 * 60))) == "back")
    }

    @Test("90 days before the install is back")
    func ninetyDays() {
        #expect(word(facts(purchased: installed.addingTimeInterval(-90 * 86_400))) == "back")
    }

    @Test("Sandbox is not known")
    func sandbox() {
        #expect(word(facts(.sandbox, purchased: Date(timeIntervalSince1970: 1_375_340_400))) == nil)
    }

    @Test("Xcode is not known")
    func xcode() {
        #expect(word(facts(.xcode, purchased: installed)) == nil)
    }

    @Test("Unverified is not known")
    func unverified() {
        #expect(word(facts(verified: false, purchased: installed)) == nil)
    }

    @Test("No date is not known")
    func noDate() {
        #expect(word(facts(purchased: nil)) == nil)
    }

    @Test("Written once and never changed")
    func writtenOnce() {
        let box = FactBox()
        note(facts(purchased: installed), box: box, firstLaunch: installed, folder: installed)
        #expect(box.facts[InstallKind.key] == "new")
        note(facts(purchased: installed.addingTimeInterval(-90 * 86_400)), box: box, firstLaunch: installed, folder: installed)
        #expect(box.facts[InstallKind.key] == "new")
        #expect(box.writes == 1)
    }

    @Test("A missing folder date falls back to the first launch")
    func folderDateMissing() {
        let box = FactBox()
        note(facts(purchased: installed.addingTimeInterval(-90 * 86_400)), box: box, firstLaunch: installed, folder: nil)
        #expect(box.facts[InstallKind.key] == "back")
    }

    @Test("Both dates missing writes nothing")
    func bothDatesMissing() {
        let box = FactBox()
        note(facts(purchased: installed), box: box, firstLaunch: nil, folder: nil)
        #expect(box.writes == 0)
    }

    @Test("A folder date later than the first launch (a restored phone): the earlier date wins, still new")
    func laterFolderDate() {
        let box = FactBox()
        let launch = installed
        let laterFolder = installed.addingTimeInterval(30 * 86_400)
        // Apple's date is 10 minutes before the first launch: new by the first launch.
        // With the later folder date as the install time it would read back.
        note(facts(purchased: launch.addingTimeInterval(-600)), box: box, firstLaunch: launch, folder: laterFolder)
        #expect(box.facts[InstallKind.key] == "new")
        #expect(InstallKind.installTime(firstLaunch: launch, folderCreated: laterFolder) == launch)
    }

    @Test("Entitlements hands the fresh purchase record to the install word")
    @MainActor
    func entitlementsWritesTheWord() async {
        let box = FactBox()
        let source = FakeStoreFactsSource()
        source.appTransactionFacts = AppTransactionFacts(environment: .production, originalAppVersion: "1",
                                                          originalPurchaseDate: installed, isVerified: true)
        let name = "InstallKindTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        let entitlements = Entitlements(source: source, defaults: defaults, secondLookDelay: 60,
                                        isOnline: { true }, launchArguments: [],
                                        installKindNote: { facts in
            InstallKind.note(facts, firstLaunch: self.installed, folderCreated: self.installed,
                             existing: { box.facts[$0] }, write: { box.facts[$0] = $1; box.writes += 1 })
        })
        await entitlements.refresh()
        #expect(box.facts[InstallKind.key] == "new")
    }

    @Test("The retry read hands a verified production record to the install word, and no other")
    @MainActor
    func retryReadHandsOver() {
        var handed = 0
        let production = facts(purchased: installed)
        #expect(InstallChannelResolver.channelAndNote(production, note: { _ in handed += 1 }) == "appStore")
        #expect(handed == 1)
        _ = InstallChannelResolver.channelAndNote(facts(verified: false, purchased: installed), note: { _ in handed += 1 })
        _ = InstallChannelResolver.channelAndNote(facts(.sandbox, purchased: installed), note: { _ in handed += 1 })
        #expect(handed == 1)
    }
}
