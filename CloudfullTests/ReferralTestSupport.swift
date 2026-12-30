//
//  ReferralTestSupport.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import Combine
import StoreKit
import UserNotifications
@testable import Cloudfull

/// The money code, as the referral sees it.
@MainActor
final class FakeReferralMoney: ReferralMoney {
    var referralPerson = ReferralPerson(access: .locked)
    var firstPurchase: Date?
    var pollResult: Entitlements.RedeemPoll = .nothing
    /// Asks the server check of the poll first; true there gives `.set`, as `Entitlements` does.
    var pollAsksServer = false
    private(set) var polls = 0
    var confirmOutcome: Entitlements.RewardOutcome = .confirmed
    private(set) var confirmed: [RewardOffer] = []
    var onCodeMonthStarted: (@MainActor () -> Void)?

    /// Holds `awaitSettled`, to change things while the first read of StoreKit runs.
    var settleGate: (() async -> Void)?
    let changes = PassthroughSubject<Void, Never>()
    var personChanges: AnyPublisher<Void, Never> { changes.eraseToAnyPublisher() }
    /// Above 0: the poll asks the server this many times, as the steps of `Entitlements` do.
    var pollSteps = 0
    /// A poll of this many seconds with no server question. A cancel ends it.
    var pollSleeps: TimeInterval = 0
    /// Holds a poll after it is counted, until the test lets it go.
    var pollGate: (() async -> Void)?
    private(set) var steps = 0
    /// A poll that hangs for this many seconds. A cancel does not end it.
    var pollHangs: TimeInterval = 0
    /// Seconds that the read of the first purchase hangs.
    var firstPurchaseHangs: TimeInterval = 0

    func awaitSettled() async { await settleGate?() }
    /// Holds a read of the first purchase, until the test lets it go.
    var firstPurchaseGate: (() async -> Void)?
    private(set) var firstPurchaseReads = 0
    func firstPurchaseDate() async -> Date? {
        firstPurchaseReads += 1
        await firstPurchaseGate?()
        await Self.hang(firstPurchaseHangs)
        return firstPurchase
    }
    func pollRedeem(serverSaysSet: @escaping @MainActor () async -> Bool) async -> Entitlements.RedeemPoll {
        polls += 1
        await pollGate?()
        await Self.hang(pollHangs)
        if pollSleeps > 0 { try? await Task.sleep(for: .seconds(pollSleeps)) }
        for _ in 0..<pollSteps {
            if Task.isCancelled { break }
            steps += 1
            if await serverSaysSet() { return .set }
            try? await Task.sleep(for: .milliseconds(10))
        }
        if pollAsksServer, await serverSaysSet() { return .set }
        return pollResult
    }
    /// The confirm hangs for this many seconds, before Apple's sheet or after Apple's answer. A cancel does not
    /// end it, as with a StoreKit read.
    var confirmHangsBeforeSheet: TimeInterval = 0
    var confirmHangsAfterAnswer: TimeInterval = 0
    /// What `sheetOpens` said.
    private(set) var sheetAllowed: [Bool] = []
    func confirmReward(answer: RewardOffer,
                       purchase: @escaping (Product, Set<Product.PurchaseOption>) async throws -> Product.PurchaseResult,
                       sheetOpens: @escaping @MainActor () -> Bool,
                       appleAnswered: @escaping @MainActor (Entitlements.RewardOutcome) -> Void) async -> Entitlements.RewardOutcome {
        confirmed.append(answer)
        await Self.hang(confirmHangsBeforeSheet)
        let allowed = sheetOpens()
        sheetAllowed.append(allowed)
        guard allowed else { return .failed }
        appleAnswered(confirmOutcome)
        await Self.hang(confirmHangsAfterAnswer)
        return confirmOutcome
    }

    /// Waits also when the calling task is cancelled.
    static func hang(_ seconds: TimeInterval) async {
        guard seconds > 0 else { return }
        await Task.detached { try? await Task.sleep(for: .seconds(seconds)) }.value
    }

    static func trial(renews: Bool = true) -> Access {
        .monthly(expiresAt: nil, isTrial: true, willAutoRenew: renews, inGracePeriod: false)
    }
    static let paid = Access.monthly(expiresAt: nil, isTrial: false, willAutoRenew: true, inGracePeriod: false)
}

@MainActor
final class FakeReferralPush: ReferralPushSystem {
    var status: UNAuthorizationStatus = .notDetermined
    var grant = true
    private(set) var asks = 0
    private(set) var registers = 0
    private(set) var unregisters = 0
    func authorizationStatus() async -> UNAuthorizationStatus { status }
    func requestAuthorization() async -> Bool {
        asks += 1
        status = grant ? .authorized : .denied
        return grant
    }
    func register() { registers += 1 }
    func unregister() { unregisters += 1 }
}

/// Everything a `ReferralStore` needs, in memory. `store()` gives a new store over the same saved values,
/// as after a new start of the app.
@MainActor
final class ReferralHarness {
    var defaults: UserDefaults
    /// The real money code, in place of the fake.
    var realMoney: ReferralMoney?
    let inboxDefaults: UserDefaults
    let server = FakeServerClient()
    let money = FakeReferralMoney()
    let push = FakeReferralPush()
    let usage: Usage
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var appTx: String? = "app-transaction"
    /// Seconds that StoreKit takes for the `AppTransaction`.
    var appTxDelay: TimeInterval = 0
    var isTestStore = true
    var isTestDelay: TimeInterval = 0
    var isOfficialBuild = true
    var appTransactionLimit: TimeInterval = 5
    var redeemLimit: TimeInterval = 16
    var redeemServerWait: TimeInterval = 1
    var configRetryDelays: [TimeInterval] = []
    private(set) var opened: [RedeemAction] = []
    var opens = true

    init() {
        defaults = Self.throwaway("main")
        inboxDefaults = Self.throwaway("inbox")
        usage = Usage(defaults: Self.throwaway("usage"))
        usage.beginSession(cold: false)
    }

    static func throwaway(_ kind: String) -> UserDefaults {
        let name = "ReferralHarness.\(kind).\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    var inbox: ReferralInbox { ReferralInbox(defaults: inboxDefaults) }

    func store(forcedOn: Bool = false) -> ReferralStore {
        ReferralStore(client: server, money: realMoney ?? money, defaults: defaults, inbox: inbox, usage: usage, pushSystem: push,
                      now: { self.now },
                      appTransaction: {
                          if self.appTxDelay > 0 { try? await Task.sleep(for: .seconds(self.appTxDelay)) }
                          return self.appTx
                      },
                      isTestStore: {
                          if self.isTestDelay > 0 { try? await Task.sleep(for: .seconds(self.isTestDelay)) }
                          return self.isTestStore
                      },
                      openApple: { action in self.open(action) },
                      isOfficialBuild: isOfficialBuild, forcedOn: forcedOn,
                      appTransactionLimit: appTransactionLimit, redeemLimit: redeemLimit,
                      redeemServerWait: redeemServerWait, configRetryDelays: configRetryDelays)
    }

    private func open(_ action: RedeemAction) -> Bool {
        opened.append(action)
        return opens
    }

    /// A store that has read the switch file.
    func ready() async -> ReferralStore {
        let store = store()
        await store.activate()
        return store
    }

    func link(_ code: String) -> URL { URL(string: "https://get.cloudfull.app/f/\(code)")! }

    func count(_ key: String) -> Int { usage.current.counts[key] ?? 0 }
    func fact(_ key: String) -> String? { usage.installFact(key) }
    var referralCounts: [String: Int] {
        usage.current.counts.filter { $0.key.hasPrefix("referral.") || $0.key.hasPrefix("notificationTap.friend") }
    }

    /// A server state of a sharer.
    func sharer(paid: Int, friends: Int, status: ReferralRewardStatus, months: Int, waiting: Int? = nil) -> ServerState {
        ServerState(code: "TSHARERA", url: "https://get.cloudfull.app/f/TSHARERA", joined: paid + 1, paid: paid,
                    monthsEarned: paid, monthsUsed: 0,
                    reward: .init(status: status, months: months, friends: friends, waiting: waiting))
    }

    static let purchase: (Product, Set<Product.PurchaseOption>) async throws -> Product.PurchaseResult = { _, _ in
        throw CancellationError()
    }
}
