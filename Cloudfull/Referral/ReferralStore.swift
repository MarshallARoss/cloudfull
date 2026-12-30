//
//  ReferralStore.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import Combine
import Network
import StoreKit
import SwiftUI
import UIKit

/// What the referral needs from the money code. The app uses `Entitlements`. A test passes a fake.
@MainActor
protocol ReferralMoney: AnyObject {
    /// The person, without the claim.
    var referralPerson: ReferralPerson { get }
    /// Waits for the first read of StoreKit (a few seconds at most). Only background work waits on it.
    func awaitSettled() async
    /// The person's first purchase of Cloudfull, or nil.
    func firstPurchaseDate() async -> Date?
    func pollRedeem(serverSaysSet: @escaping @MainActor () async -> Bool) async -> Entitlements.RedeemPoll
    /// `sheetOpens` is asked before Apple's sheet: false means that the caller gave up, so no sheet may open.
    /// `appleAnswered` comes as soon as the sheet closed with an answer, before the plan is read again.
    func confirmReward(answer: RewardOffer,
                       purchase: @escaping (Product, Set<Product.PurchaseOption>) async throws -> Product.PurchaseResult,
                       sheetOpens: @escaping @MainActor () -> Bool,
                       appleAnswered: @escaping @MainActor (Entitlements.RewardOutcome) -> Void) async -> Entitlements.RewardOutcome
    var onCodeMonthStarted: (@MainActor () -> Void)? { get set }
    /// Fires when the person's plan changes, so the server hears the new kind at once.
    var personChanges: AnyPublisher<Void, Never> { get }
}

extension Entitlements: ReferralMoney {
    var referralPerson: ReferralPerson {
        ReferralPerson(access: access, everPaid: everPaid, isFamilyPlan: isFamilyPlan, trialExpiredUnpaid: trialExpiredUnpaid)
    }

    func awaitSettled() async {
        var waits = 0
        while !firstReadDone, waits < 60, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
            waits += 1
        }
    }

    func confirmReward(answer: RewardOffer,
                       purchase: @escaping (Product, Set<Product.PurchaseOption>) async throws -> Product.PurchaseResult,
                       sheetOpens: @escaping @MainActor () -> Bool,
                       appleAnswered: @escaping @MainActor (RewardOutcome) -> Void) async -> RewardOutcome {
        await confirmReward(answer: answer) { product, options in
            guard sheetOpens() else { throw CancellationError() }
            let result = try await purchase(product, options)
            appleAnswered(self.said(result))
            return result
        }
    }

    /// Apple's answer alone, with the same rule as `confirmReward` for a period that ended.
    private func said(_ result: Product.PurchaseResult) -> RewardOutcome {
        switch result {
        case .success(let verification):
            guard case .verified(let transaction) = verification else { return .failed }
            let ended = transaction.revocationDate != nil || transaction.expirationDate.map { $0 <= Date() } == true
            return ended && access == .locked ? .failed : .confirmed
        case .userCancelled: return .cancelled
        case .pending: return .pending
        @unknown default: return .failed
        }
    }

    var personChanges: AnyPublisher<Void, Never> {
        $access.map { _ in () }.merge(with: $isFamilyPlan.map { _ in () }).eraseToAnyPublisher()
    }

    func firstPurchaseDate() async -> Date? {
        if case .legacy = access { return .distantPast }
        var first: Date?
        for await result in Transaction.all {
            guard case .verified(let transaction) = result, StoreProducts.isUnlockProduct(transaction.productID),
                  transaction.ownershipType == .purchased else { continue }
            first = min(first ?? transaction.purchaseDate, transaction.purchaseDate)
        }
        return first
    }

    func pollRedeem(serverSaysSet: @escaping @MainActor () async -> Bool) async -> RedeemPoll {
        await pollAfterRedeem(serverSaysSet: serverSaysSet)
    }
}

/// The friend's side, spec 4.4.
enum ReferralFriendState: Equatable {
    case none
    case checking
    /// A code is kept and the server did not answer yet.
    case waiting
    case added
    case redeeming
    /// The free month runs.
    case started
    /// Free week: Apple has the offer, the month starts after the week.
    case set
    case paid
}

/// How a code check ended.
enum ReferralCodeResult: Equatable {
    /// `openAppleNow`: the free week, so the sheet closes and Apple's page opens at once.
    case added(openAppleNow: Bool)
    /// Free week with auto-renew off (line N9).
    case savedForLater
    case badCode, ownCode, hadPlan
    /// The text holds no code.
    case noCode
    /// No connection (words of screen 27). The code stays.
    case offline
    /// Our server has a problem (line N8). The code stays.
    case busy
    /// The code is kept and nothing is sent now.
    case kept
}

enum ReferralStartResult: Equatable {
    case opened
    /// Free week with auto-renew off (line N9).
    case waitsForWeek
    case offline, busy
    case refused(ReferralCodeResult)
}

enum ReferralShareResult: Equatable {
    case ready(URL)
    case offline, busy
}

enum ReferralConfirmResult: Equatable {
    case confirmed, cancelled, pending, failed, offline, busy
    /// The server says there is nothing to confirm now.
    case notReady
}

enum ReferralForgetResult: Equatable {
    case done, offline, busy
}

/// The state of "Give a month, get a month" on this phone. It is saved in `UserDefaults` with the prefix
/// `referral.`. No launch step and no price screen waits for it, and with the server down every screen of the
/// app works as before. With the switch off it sends only the switch read.
@MainActor
final class ReferralStore: ObservableObject {
    static let shared = ReferralStore.live()

    enum Key {
        static let preview = "referral.preview"
        static let code = "referral.code"
        static let state = "referral.state"
        static let pendingCode = "referral.pendingCode"
        static let pendingSource = "referral.pendingSource"
        static let pendingSavedAt = "referral.pendingSavedAt"
        /// Codes that a newer one replaced before the server judged it.
        static let olderPending = "referral.olderPending"
        /// The `kind` of the last `/v1/me` that the server took.
        static let sentKind = "referral.sentKind"
        static let claimSource = "referral.claimSource"
        /// `set` or `started`.
        static let claimPhase = "referral.claimPhase"
        /// The claim was made, or Apple's page opened, in the free week.
        static let claimInWeek = "referral.claimInWeek"
        static let confirmedAt = "referral.confirmedAt"
        static let giftDue = "referral.giftDue"
        static let giftShown = "referral.giftShown"
        static let addedDue = "referral.addedDue"
        static let seenPaid = "referral.seenPaid"
        /// The friends of the last reward screen, for the row and the price screen.
        static let cardFriends = "referral.cardFriends"
        /// The paid count at the last count of price screen 15.
        static let paywallPaid = "referral.paywallPaid"
        static let lastSync = "referral.lastSync"
        static let backSynced = "referral.backSynced"
        /// The first tap on Apple's page for this claim.
        static let appleTappedAt = "referral.appleTappedAt"
        /// The tap on Apple's page whose check found nothing.
        static let checkedTap = "referral.checkedTap"
        static let claimedAt = "referral.claimedAt"
        /// The server gave this install a code or a claim.
        static let usedServer = "referral.usedServer"
        /// The data set changed: one `/v1/me` brings this person's values back.
        static let resync = "referral.resync"
    }

    static let activeSyncGap: TimeInterval = 15 * 60
    static let screenSyncGap: TimeInterval = 60
    static let olderPendingCap = 3
    /// How long the price screen keeps the code state while StoreKit does not show Apple's offer.
    static let appleWait: TimeInterval = 3600
    /// A friend who has not paid after this long asks less often.
    static let oldClaimAge: TimeInterval = 40 * 86400
    static let oldClaimSyncGap: TimeInterval = 12 * 3600

    private let client: ServerClient
    private let money: ReferralMoney
    private let defaults: UserDefaults
    private let inbox: ReferralInbox
    private let usage: Usage
    private let now: () -> Date
    private let appTransaction: () async -> String?
    private let openApple: (RedeemAction) async -> Bool
    private let isOfficialBuild: Bool
    private let configStore: ServerConfigStore
    /// The longest wait for StoreKit's `AppTransaction`, the check after a redeem, and one server answer in it.
    private let appTransactionLimit: TimeInterval
    private let redeemLimit: TimeInterval
    private let redeemServerWait: TimeInterval
    /// The waits before the switch read is tried again.
    private let configRetryDelays: [TimeInterval]
    let push: ReferralPush

    /// A screen that a link or a message asked for. The layer shows it and calls `routeHandled()`.
    @Published private(set) var route: ReferralRoute?
    @Published private(set) var isChecking = false
    @Published private(set) var isRedeeming = false
    @Published private(set) var isConfirming = false
    /// Screen 43 waits.
    @Published private(set) var pushAskDue = false
    /// The free month did not go through at this visit, so the price screen shows its normal offers: the person
    /// can always buy. The code or the month stays saved, and the next visit offers it again.
    @Published private(set) var offerFellBack = false
    /// Apple's address for the free month. Memory only: a new claim gives it again.
    private var redeem: RedeemAction?
    private var started = false
    private var polling = false
    /// A check was asked for while one ran.
    private var askedAgain = false
    /// Goes up at each `.background` and at each good claim.
    private var visit = 0
    /// The app went to the background during the check that runs.
    private var leftDuringCheck = false
    /// A check was asked for after that: the person is back.
    private var cameBack = false
    /// The app is in the background since the last activation.
    private var away = false
    /// The code of the link or App Clip that `arrive` works on now.
    private var arriving: [String] = []
    /// The retry of the waiting code stood back for the code of `arrive`, so that run sends it again if it fails.
    private var retrySkipped = false
    /// The next reads of the switches after a failed one, while a code waits.
    private var switchRetry: Task<Void, Never>?
    private var isRetryingSwitch = false
    private var claimChain: Task<ReferralCodeResult, Never>?
    /// The `me` calls go one after the other: the server keeps what it hears last.
    private var meChain: Task<ServerFailure?, Never>?
    /// "Delete my data" raises it: a run that started before stops after its next wait.
    private var generation = 0
    private var personWatch: AnyCancellable?
    private var activation: Task<Void, Never>?
    /// "Delete my data" runs: nothing new goes to the server.
    private var forgetting = false
    /// The `me`, `claim` and `reward` calls that are at the server now.
    private var serverCalls = 0
    private var monitor: NWPathMonitor?
    private var wasOffline = false
    /// The call that a tap or an event started on the side. Tests await it.
    private(set) var background: Task<Void, Never>?

    init(client: ServerClient,
         money: ReferralMoney,
         defaults: UserDefaults = .standard,
         inbox: ReferralInbox = .shared,
         usage: Usage? = nil,
         pushSystem: ReferralPushSystem? = nil,
         now: @escaping () -> Date = Date.init,
         appTransaction: @escaping () async -> String? = ReferralStore.liveAppTransaction,
         isTestStore: @escaping () async -> Bool? = ReferralStore.liveIsTestStore,
         openApple: @escaping (RedeemAction) async -> Bool = ReferralStore.liveOpenApple,
         isOfficialBuild: Bool = StoreProducts.isOfficialBuild,
         forcedOn: Bool = false,
         appTransactionLimit: TimeInterval = 5,
         redeemLimit: TimeInterval = 16,
         redeemServerWait: TimeInterval = 1,
         configRetryDelays: [TimeInterval] = [5, 15, 30]) {
        self.configRetryDelays = configRetryDelays
        self.appTransactionLimit = appTransactionLimit
        self.redeemLimit = redeemLimit
        self.redeemServerWait = redeemServerWait
        self.client = client
        self.money = money
        self.defaults = defaults
        self.inbox = inbox
        let usage = usage ?? .shared
        self.usage = usage
        self.now = now
        self.appTransaction = appTransaction
        self.openApple = openApple
        self.isOfficialBuild = isOfficialBuild
        configStore = ServerConfigStore(client: client, defaults: defaults, now: now, forcedOn: forcedOn,
                                        isTest: { await ReferralStore.within(appTransactionLimit) { await isTestStore() } })
        push = ReferralPush(system: pushSystem ?? SystemReferralPush(), defaults: defaults, usage: usage, now: now)
        push.send = { [weak self] in _ = await self?.sync() }
        push.sendWhenDue = { [weak self] in await self?.syncIfDue(gap: ReferralStore.activeSyncGap) }
        configStore.onDataSetChanged = { [weak self] in self?.dropServerValues() }
    }

    private static func live() -> ReferralStore {
        var client: ServerClient = LiveServerClient()
        var forcedOn = false
        // A fork has no business with our host, and a unit test run never calls it.
        if !StoreProducts.isOfficialBuild || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            client = NoServerClient()
        }
        var transaction: () async -> String? = ReferralStore.liveAppTransaction
        #if DEBUG
        for argument in ProcessInfo.processInfo.arguments {
            if argument == "-cloudfull-referral-on" { forcedOn = true }
            if argument.hasPrefix("-cloudfull-server=") {
                let value = String(argument.dropFirst("-cloudfull-server=".count))
                if value == "fake" || value == "fake-sheet" {
                    // The fake server checks nothing, so a UI test needs no `AppTransaction` of a test store.
                    let fake = FakeServerClient()
                    if value == "fake-sheet" { fake.redeemAction = .sheet(code: "friend-month") }
                    client = fake
                    transaction = { "fake-app-transaction" }
                } else if let base = URL(string: value) {
                    client = LiveServerClient(base: base)
                }
            }
        }
        #endif
        return ReferralStore(client: client, money: Entitlements.shared, appTransaction: transaction, forcedOn: forcedOn)
    }

    static func liveAppTransaction() async -> String? {
        // `shared` never shows a sign-in sheet. `refresh()` can, so it is never called here.
        guard let result = try? await AppTransaction.shared else { return nil }
        return result.jwsRepresentation
    }

    static func liveIsTestStore() async -> Bool? {
        guard let result = try? await AppTransaction.shared else { return nil }
        let environment = LiveStoreFactsSource.facts(from: result).environment
        return environment == .sandbox || environment == .xcode
    }

    /// The answer of `work`, or nil after `limit` seconds. A StoreKit read can hang and cannot be cancelled, so
    /// it is left to end by itself.
    static func within<T>(_ limit: TimeInterval, _ work: @escaping @MainActor () async -> T?) async -> T? {
        await withCheckedContinuation { continuation in
            let first = FirstAnswer(continuation)
            Task { @MainActor in first.give(await work()) }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(limit))
                first.give(nil)
            }
        }
    }

    private func readAppTransaction() async -> String? {
        let read = appTransaction
        return await Self.within(appTransactionLimit) { await read() }
    }

    /// Apple's code sheet. False only with no window to open it in. A sheet that the person closed with X throws
    /// `StoreKitError.userCancelled`, and Apple shows its own errors inside the sheet: every throw is a return from
    /// Apple like every other one (G4-4).
    static func presentCodeSheet(_ present: (() async throws -> Void)?) async -> Bool {
        guard let present else { return false }
        try? await present()
        return true
    }

    /// Opens Apple's page, or (sandbox) copies our one-time code and opens Apple's sheet.
    static func liveOpenApple(_ action: RedeemAction) async -> Bool {
        switch action {
        case .link(let url):
            return await UIApplication.shared.open(url)
        case .sheet(let code):
            UIPasteboard.general.string = code
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
            return await presentCodeSheet(scene.map { scene in
                { try await AppStore.presentOfferCodeRedeemSheet(in: scene) }
            })
        }
    }

    // MARK: - What the screens read

    var config: ServerConfig { configStore.current }
    /// The feature is on for this install: the switch, or a preview code.
    var isOn: Bool { isOfficialBuild && (config.referral || defaults.bool(forKey: Key.preview)) }

    var person: ReferralPerson {
        var person = money.referralPerson
        person.claim = ruleClaim
        return person
    }
    var personType: ReferralPersonType { ReferralRules.type(person) }
    var shareVariant: ReferralShareVariant { ReferralRules.shareVariant(person) }

    /// The person's own code and link.
    var ownCode: String? { defaults.string(forKey: Key.code) }
    var ownLink: URL? { ownCode.flatMap(ReferralCode.link(for:)) }

    /// The last server answer. The counts card shows 0, 0, 0 without one.
    var serverState: ServerState {
        defaults.data(forKey: Key.state).flatMap { try? JSONDecoder().decode(ServerState.self, from: $0) } ?? ServerState()
    }

    var pendingCode: String? { defaults.string(forKey: Key.pendingCode) }
    /// The claim that this install saved, else the one that the server knows for this Apple Account.
    var claimCode: String? { SavedClaim.current(defaults: defaults)?.code ?? serverState.claim?.code }
    var claimStatus: ReferralClaimStatus? {
        let saved = SavedClaim.current(defaults: defaults).flatMap { ReferralClaimStatus(rawValue: $0.status) }
        guard let remote = serverState.claim?.status else { return saved }
        return saved.map { max($0, remote) } ?? remote
    }

    /// Apple has the friend's offer, or this install saw the free month start or set.
    private var offerIsSet: Bool {
        serverState.claim?.accepted == true || defaults.string(forKey: Key.claimPhase) != nil
            || usage.installFact("referral.joined") != nil
    }

    /// The claim as the rules see it. The 7 free days are a "joined" too, with no offer from Apple on them: the
    /// friend's free month is still theirs, so the way to Apple stays open.
    private var ruleClaim: ReferralClaimStatus? {
        claimStatus == .joined && !offerIsSet ? .added : claimStatus
    }

    /// Apple has the offer (our server says so) and StoreKit on this phone does not show it yet.
    private var appleHasOffer: Bool {
        let person = money.referralPerson
        return claimStatus == .joined && SavedClaim.current(defaults: defaults) != nil
            && serverState.claim?.accepted == true && defaults.string(forKey: Key.claimPhase) == nil
            && usage.installFact("referral.joined") == nil && person.access == .locked && !person.everPaid
    }

    /// The wait for StoreKit ends `appleWait` after the first tap on Apple's page, so the person can always buy.
    private var waitsForApple: Bool {
        guard appleHasOffer, let tapped = defaults.object(forKey: Key.appleTappedAt) as? Date else { return false }
        let age = now().timeIntervalSince(tapped)
        return age >= 0 && age < Self.appleWait
    }

    private var inTrial: Bool {
        if case .monthly(_, let isTrial, _, _) = money.referralPerson.access { return isTrial }
        return false
    }

    var friendState: ReferralFriendState {
        if isChecking { return .checking }
        if let status = ruleClaim {
            if status >= .paid { return .paid }
            switch defaults.string(forKey: Key.claimPhase) {
            case "started": return .started
            case "set": return .set
            default: break
            }
            if status == .joined { return .started }
            return isRedeeming ? .redeeming : .added
        }
        return pendingCode == nil ? .none : .waiting
    }

    var mayAddCode: Bool { ReferralRules.mayAddCode(person, trialCode: config.trialCode) }
    /// "Got a link or code?" in Settings.
    var showsCodeRow: Bool { isOn && mayAddCode }
    /// The gift row in Settings.
    var showsGiftRow: Bool { isOn && ReferralRules.canShare(person) }
    var showsPushSwitch: Bool { isOn && push.asked }

    private var seenPaid: Int? { defaults.object(forKey: Key.seenPaid) as? Int }
    private var confirmedAt: Date? { defaults.object(forKey: Key.confirmedAt) as? Date }
    private var cardFriends: Int? { defaults.object(forKey: Key.cardFriends) as? Int }

    /// The months of the row "Your free month is ready", or nil.
    var readyMonths: Int? {
        guard isOn, ReferralRules.earns(person) else { return nil }
        return ReferralRules.readyMonths(serverState.reward, confirmedAt: confirmedAt, now: now())
    }

    /// The screen for friends who paid since the last one, or nil.
    var rewardCard: ReferralRewardCard? {
        guard isOn, ReferralRules.earns(person) else { return nil }
        let state = serverState
        return ReferralRules.rewardCard(state.reward, paid: state.paid, seenPaid: seenPaid ?? state.paid,
                                        confirmedAt: confirmedAt, now: now())
    }

    /// The card that the Settings row opens again.
    var rowCard: ReferralRewardCard? {
        guard let months = readyMonths else { return nil }
        return .ready(friends: cardFriends ?? months, months: months)
    }

    var priceState: ReferralPriceState {
        // The offers of the normal screen do not come back between Apple's answer and StoreKit's.
        if isOn, waitsForApple { return .codeAdded }
        if offerFellBack { return .normal }
        let state = serverState
        let new = state.paid - (seenPaid ?? state.paid)
        // The saved claim, not `friendState`: a check in the middle of a tap must not change the price screen.
        let claimAdded = ruleClaim == .added && defaults.string(forKey: Key.claimPhase) == nil
        return ReferralRules.priceState(featureOn: isOn, person: person, claimAdded: claimAdded,
                                        reward: state.reward, friends: new > 0 ? new : (cardFriends ?? 1),
                                        confirmedAt: confirmedAt, now: now())
    }

    /// With the switch off nothing of ours is due, so Empty Bin asks its rating question as before.
    var isGiftDue: Bool { isOn && defaults.bool(forKey: Key.giftDue) && !defaults.bool(forKey: Key.giftShown) }
    var isAddedDue: Bool { isOn && defaults.bool(forKey: Key.addedDue) }
    private var isRewardDue: Bool { rewardCard != nil && personType != .lapsed }
    /// The rating question waits while one of our screens is due.
    var holdsRating: Bool { isOn && (isGiftDue || isAddedDue || isRewardDue || pushAskDue) }

    /// The next full screen of the root layer, or nil. `screenUp`: one of ours is up.
    func nextCover(gateClear: Bool, streakCoverUp: Bool, streakPillUp: Bool, streakMessageDue: Bool,
                   screenUp: Bool) -> ReferralCoverKind? {
        ReferralRules.nextCover(ReferralCoverInputs(
            featureOn: isOn, gateClear: gateClear, streakCoverUp: streakCoverUp, streakPillUp: streakPillUp,
            streakMessageDue: streakMessageDue, screenUp: screenUp, addedDue: isAddedDue, rewardDue: isRewardDue,
            giftDue: isGiftDue && ReferralRules.canShare(person), pushAskDue: pushAskDue))
    }

    private func changed() { objectWillChange.send() }

    /// The app went to the background: this visit of the price screen ended.
    func priceVisitEnded() {
        leftDuringCheck = true
        visit += 1
        // A return or a call that came before this leave starts no check in the background.
        cameBack = false
        askedAgain = false
        away = true
        offerAgain()
    }

    private func offerAgain() {
        if offerFellBack { offerFellBack = false }
    }

    // MARK: - Life of the app

    /// Call at launch, from `didFinishLaunching`. No wait, no network.
    func start() {
        guard !started else { return }
        started = true
        money.onCodeMonthStarted = { [weak self] in self?.codeMonthStarted() }
        // `@Published` fires before the new value is there, so the look comes one turn later.
        personWatch = money.personChanges.sink { [weak self] in
            Task { @MainActor in self?.personChanged() }
        }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in self?.pathChanged(online: online) }
        }
        monitor.start(queue: DispatchQueue(label: "cloudfull.referral.path"))
        self.monitor = monitor
    }

    private func pathChanged(online: Bool) {
        if online, wasOffline { background = Task { await self.networkCameBack() } }
        wasOffline = !online
    }

    /// The plan changed since the server heard it.
    private var kindIsNew: Bool {
        guard let sent = defaults.string(forKey: Key.sentKind),
              let kind = ReferralRules.wireKind(money.referralPerson) else { return false }
        return sent != kind
    }

    private func personChanged() {
        changed()
        guard isOn, ownCode != nil || claimStatus.map({ $0 < .paid }) == true else { return }
        // The kind is compared after the first read of StoreKit, and after a call that runs now.
        background = Task { _ = await self.sync(onlyIf: { self.kindIsNew }) }
    }

    /// Call at each `.active`.
    func appBecameActive() {
        background = Task { await self.activate() }
    }

    /// The work of `appBecameActive`, one run after the other.
    func activate() async {
        away = false
        start()
        let previous = activation
        let task = Task { @MainActor in
            await previous?.value
            await self.runActivation()
        }
        activation = task
        await task.value
    }

    private func runActivation() async {
        expireConfirmed()
        // The reads that were due stop here. This return reads anew.
        switchRetry?.cancel()
        await switchRetry?.value
        switchRetry = nil
        let entry = inbox.take()
        // Saved before any wait, so a code survives a kill.
        if let entry { savePending(entry.code, source: .link, savedAt: entry.savedAt) }
        if let entry {
            await arrive(entry.code, savedAt: entry.savedAt)
        } else {
            await configStore.refresh()
            changed()
        }
        retrySwitchLater()
        guard isOn else {
            // With the switch off nothing goes out, except an "off" for the messages that still waits.
            if push.isOffPending { await sync() }
            return
        }
        await push.refresh()
        if entry == nil { await retryPending() }
        // A run that waited for its turn can come here after a leave: the next return checks.
        if !away { await pollRedeem() }
        if defaults.bool(forKey: Key.resync) { await sync() }
        await syncIfDue(gap: Self.activeSyncGap)
        await syncNewPhone()
    }

    /// The price screen is on the screen. It never waits for this.
    func priceScreenAppeared() async {
        offerAgain()
        await configStore.refresh()
        changed()
        // The screen's task is cancelled when it goes away, so the reads stop with it.
        await retrySwitch(while: { true })
        guard isOn else { return }
        await retryPending()
    }

    /// A code waits and the switches did not come: they are read again.
    private func retrySwitchLater() {
        guard configStore.lastReadFailed, pendingCode != nil, switchRetry == nil else { return }
        switchRetry = Task {
            await self.retrySwitch(while: { self.pendingCode != nil })
            self.switchRetry = nil
        }
    }

    /// After a failed read: again after each of `configRetryDelays`, then not before the next `.active`.
    private func retrySwitch(while needed: () -> Bool) async {
        guard !isRetryingSwitch else { return }
        isRetryingSwitch = true
        defer { isRetryingSwitch = false }
        for delay in configRetryDelays {
            guard configStore.lastReadFailed else { return }
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard needed(), !forgetting else { return }
            await configStore.refresh()
            changed()
            if !configStore.lastReadFailed {
                // A link's code takes the whole way in: it can be a preview code, or ask for a screen.
                if let next = pending, next.source == .link { await arrive(next.code, savedAt: next.savedAt) }
                if isOn { await retryPending() }
                return
            }
        }
    }

    func networkCameBack() async {
        // The person did not leave: a check that runs stays a check of this visit.
        offerAgain()
        await configStore.refresh()
        changed()
        guard isOn else { return }
        await retryPending()
        await syncIfDue(gap: Self.activeSyncGap)
    }

    private func expireConfirmed() {
        guard let confirmedAt, !ReferralRules.isConfirmed(at: confirmedAt, now: now()) else { return }
        defaults.removeObject(forKey: Key.confirmedAt)
        changed()
    }

    // MARK: - Links

    /// A universal link. True when the address is ours, so the caller stops.
    @discardableResult
    func open(url: URL) -> Bool {
        guard ReferralRules.isDeleteLink(url) || ReferralRules.code(in: url) != nil else { return false }
        background = Task { await self.handle(url: url) }
        return true
    }

    func handle(url: URL) async {
        start()
        // Delete works in every state of the switch, for everybody.
        if ReferralRules.isDeleteLink(url) {
            route = .delete
            return
        }
        guard let code = ReferralRules.code(in: url) else { return }
        await arrive(code, savedAt: now())
        retrySwitchLater()
    }

    /// A code that just came in, by a link or the App Clip.
    private func arrive(_ code: String, savedAt: Date) async {
        guard !forgetting else { return }
        // Until the end of this run the code is this run's: the retry of a waiting code leaves it alone, so the
        // link gets its answer.
        arriving.append(code)
        retrySkipped = false
        // One entry only: the same link can be here two times.
        defer { if let index = arriving.firstIndex(of: code) { arriving.remove(at: index) } }
        let run = generation
        // The same code again keeps the time when the phone first got it.
        let waited = waitingSince(code) != nil
        let savedAt = waitingSince(code) ?? savedAt
        // Saved before any wait, so a code survives a kill. The own code is never claimed.
        if code != ownCode { savePending(code, source: .link, savedAt: savedAt) }
        await configStore.refresh(force: !isOn)
        guard !isStale(run) else { return }
        // A preview code turns the feature on for this install.
        if isOfficialBuild, config.isPreview(code) { defaults.set(true, forKey: Key.preview) }
        changed()
        guard isOn else {
            // No good answer yet: keep the code. A switch that says off: a link does nothing.
            if !configStore.lastReadFailed, !waited { clearPending(code) }
            return
        }
        await money.awaitSettled()
        guard !isStale(run) else { return }
        // Got before the first purchase (the App Clip, then a plan while offline): the server decides.
        // No answer from StoreKit: the code waits.
        guard let bought = await boughtSince(savedAt), !isStale(run) else { return }
        // The last code wins: one that a newer code replaced or set aside during a wait is left alone.
        guard code == ownCode || pendingCode == code else { return }
        if bought {
            retryAfterRefusal(await claimForLink(code, savedAt: savedAt, run: run))
            return
        }
        switch ReferralRules.linkAction(code: code, ownCode: ownCode, person: person, trialCode: config.trialCode) {
        case .share:
            clearPending(code)
            route = .share
        case .claim:
            // A server "had a plan" for a person who is locked now: the plan ended, or it was refunded.
            let result = await claimForLink(code, savedAt: savedAt, run: run)
            if result == .hadPlan, !isStale(run), person.access == .locked {
                route = .codeBox(code: code, hadPlan: true)
            }
            retryAfterRefusal(result)
        case .codeBox:
            route = .codeBox(code: code, hadPlan: false)
        case .keep:
            if claimStatus != nil { clearPending(code) }
        case .codeBoxHadPlan:
            clearPending(code)
            route = .codeBox(code: code, hadPlan: true)
        case .alreadyHave:
            clearPending(code)
            route = .alreadyHave
        }
    }

    /// The claim of a link. When it fails and the retry of the waiting code stood back for it in this visit,
    /// nobody else sends it: it goes one more time.
    private func claimForLink(_ code: String, savedAt: Date, run: Int) async -> ReferralCodeResult {
        let result = await claim(code, source: .link, savedAt: savedAt, retry: true)
        guard result == .offline || result == .busy, retrySkipped, !isStale(run) else { return result }
        return await claim(code, source: .link, savedAt: savedAt, retry: true)
    }

    func routeHandled() { route = nil }

    /// The price became due while the code box was open: the box closed, and it opens again over the price
    /// screen with the same code.
    func keepCodeBox(text: String, source: ClaimSource) {
        guard isOn, !text.isEmpty else { return }
        route = .codeBox(code: text, hadPlan: false, source: source)
    }

    /// A refused code gave way to the one that waited before it: that one goes out now.
    private func retryAfterRefusal(_ result: ReferralCodeResult) {
        guard result == .badCode || result == .ownCode || result == .hadPlan, pendingCode != nil else { return }
        background = Task { await self.retryPending() }
    }

    /// The person may not add a code now, but bought only after this code came in.
    /// Nil when StoreKit does not answer in time.
    private func boughtSince(_ savedAt: Date) async -> Bool? {
        guard !mayAddCode || personType == .freeWeek else { return false }
        let money = money
        let read = await Self.within(appTransactionLimit) { () -> Date?? in .some(await money.firstPurchaseDate()) }
        guard let first = read else { return nil }
        return first.map { savedAt < $0 } ?? false
    }

    // MARK: - The claim

    /// A run that started before "Delete my data" stops after its next wait.
    private func isStale(_ run: Int) -> Bool { forgetting || run != generation }

    private struct WaitingCode: Codable {
        var code: String
        var source: String
        var savedAt: Double
    }

    /// Oldest first.
    private var olderPending: [WaitingCode] {
        get {
            defaults.data(forKey: Key.olderPending)
                .flatMap { try? JSONDecoder().decode([WaitingCode].self, from: $0) } ?? []
        }
        set {
            if newValue.isEmpty {
                defaults.removeObject(forKey: Key.olderPending)
            } else {
                defaults.set(try? JSONEncoder().encode(newValue), forKey: Key.olderPending)
            }
        }
    }

    private func savePending(_ code: String, source: ClaimSource, savedAt: Date) {
        guard !forgetting else { return }
        // The same code again never moves its time.
        let at = waitingSince(code) ?? savedAt
        var older = olderPending.filter { $0.code != code }
        // A newer code does not destroy the one that waits: the server has not judged the new one yet.
        if let current = pending, current.code != code {
            older.removeAll { $0.code == current.code }
            older.append(WaitingCode(code: current.code, source: current.source.rawValue,
                                     savedAt: current.savedAt.timeIntervalSince1970))
        }
        // Typed codes never push out the code of a link or the App Clip.
        while older.count > Self.olderPendingCap {
            older.remove(at: older.firstIndex { $0.source != ClaimSource.link.rawValue } ?? 0)
        }
        olderPending = older
        setPending(code, source: source.rawValue, savedAt: at.timeIntervalSince1970)
    }

    private func setPending(_ code: String, source: String, savedAt: Double) {
        defaults.set(savedAt, forKey: Key.pendingSavedAt)
        defaults.set(code, forKey: Key.pendingCode)
        defaults.set(source, forKey: Key.pendingSource)
        changed()
    }

    /// When the phone got this code, if it waits (also under a newer one).
    private func waitingSince(_ code: String) -> Date? {
        if pendingCode == code { return pending?.savedAt }
        return olderPending.last { $0.code == code }.map { Date(timeIntervalSince1970: $0.savedAt) }
    }

    /// This code was refused or is not wanted. The one before it waits again.
    private func clearPending(_ code: String) {
        var older = olderPending.filter { $0.code != code }
        if pendingCode == code {
            if let before = older.popLast() {
                setPending(before.code, source: before.source, savedAt: before.savedAt)
            } else {
                dropPending()
            }
        }
        olderPending = older
    }

    /// The server took this code: it wins over every code before it.
    private func acceptPending(_ code: String) {
        if pendingCode == code {
            dropPending()
        } else if let index = olderPending.lastIndex(where: { $0.code == code }) {
            olderPending = Array(olderPending[(index + 1)...])
        }
    }

    private func dropPending() {
        for key in [Key.pendingCode, Key.pendingSource, Key.pendingSavedAt, Key.olderPending] {
            defaults.removeObject(forKey: key)
        }
        changed()
    }

    private var pending: (code: String, source: ClaimSource, savedAt: Date)? {
        guard let code = pendingCode else { return nil }
        let source = defaults.string(forKey: Key.pendingSource).flatMap(ClaimSource.init(rawValue:)) ?? .link
        let at = defaults.object(forKey: Key.pendingSavedAt) as? Double
        return (code, source, at.map(Date.init(timeIntervalSince1970:)) ?? now())
    }

    /// `arrive` works on this code, so the retry of the waiting code leaves it alone.
    private func leftToArrive(_ code: String) -> Bool {
        guard arriving.contains(code) else { return false }
        retrySkipped = true
        return true
    }

    /// The code that waits for the server. A refused one gives way to the one before it.
    private func retryPending() async {
        let run = generation
        var tried: Set<String> = []
        while isOn, let next = pending, !leftToArrive(next.code), tried.insert(next.code).inserted {
            await money.awaitSettled()
            guard !isStale(run), pendingCode == next.code, !leftToArrive(next.code) else { return }
            // In the free week a code from a link is sent by the person's own tap on "Add". A code that was here
            // before the free week started goes at once.
            if next.source == .link, personType == .freeWeek {
                guard await boughtSince(next.savedAt) == true, !isStale(run) else { return }
            }
            let result = await claim(next.code, source: next.source, savedAt: next.savedAt, retry: true,
                                     waiting: true)
            guard result == .badCode || result == .ownCode || result == .hadPlan else { return }
        }
    }

    /// The code box (screen 21): what the person pasted or typed.
    func submit(text: String, source: ClaimSource) async -> ReferralCodeResult {
        guard let code = ReferralCode.parse(text) else {
            usage.referralPasteResult(.noCode)
            return .noCode
        }
        let savedAt = waitingSince(code) ?? now()
        savePending(code, source: source, savedAt: savedAt)
        let result = await claim(code, source: source, savedAt: savedAt)
        // A code that came by a link has no paste result: its source and the server show it.
        switch source == .link ? .kept : result {
        case .added, .savedForLater: usage.referralPasteResult(.good)
        case .badCode: usage.referralPasteResult(.badCode)
        case .ownCode: usage.referralPasteResult(.ownCode)
        case .hadPlan: usage.referralPasteResult(.hadPlan)
        case .offline: usage.referralPasteResult(.offline)
        case .noCode, .busy, .kept: break
        }
        retryAfterRefusal(result)
        return result
    }

    /// One claim at a time. `retry`: a code that waits, so it goes only while it still waits. `waiting`: sent by
    /// `retryPending`, which gives way to a link that works on the same code.
    private func claim(_ code: String, source: ClaimSource, savedAt: Date, counts: Bool = true,
                       retry: Bool = false, waiting: Bool = false) async -> ReferralCodeResult {
        let run = generation
        let previous = claimChain
        let task = Task { @MainActor () -> ReferralCodeResult in
            _ = await previous?.value
            if retry, self.pendingCode != code { return .kept }
            return await self.claimNow(code, source: source, savedAt: savedAt, counts: counts, waiting: waiting,
                                       run: run)
        }
        claimChain = task
        return await task.value
    }

    private func claimNow(_ code: String, source: ClaimSource, savedAt: Date, counts: Bool, waiting: Bool,
                          run: Int) async -> ReferralCodeResult {
        guard !isStale(run) else { return .busy }
        // A screen that was up when the switch went off sends nothing.
        guard isOn else { return .kept }
        if code == ownCode {
            clearPending(code)
            return .ownCode
        }
        await money.awaitSettled()
        guard !isStale(run) else { return .busy }
        var bought = true
        if !ReferralRules.mayAddCode(person, trialCode: config.trialCode) {
            guard let answer = await boughtSince(savedAt), !isStale(run) else { return .busy }
            bought = answer
        }
        // A link that came during these waits answers for this code.
        if waiting, leftToArrive(code) { return .kept }
        if !bought {
            if personType == .freeWeek, !config.trialCode, claimStatus == nil { return .kept }
            clearPending(code)
            return .hadPlan
        }
        let inWeek = personType == .freeWeek
        let renews = ReferralRules.renews(person)
        isChecking = true
        defer { isChecking = false }
        guard let appTx = await readAppTransaction(), !isStale(run) else { return .busy }
        serverCalls += 1
        defer { serverCalls -= 1 }
        let answer: ClaimAnswer
        do {
            answer = try await client.claim(ClaimRequest(appTx: appTx, code: code, source: source,
                                                         savedAt: Int(savedAt.timeIntervalSince1970)))
        } catch {
            return (error as? ServerFailure) == .offline ? .offline : .busy
        }
        switch answer {
        case .good(let action, let state):
            let claimed = state.claim?.code ?? code
            let before = SavedClaim.current(defaults: defaults)?.code
            // The server keeps an older claim that is joined (3.4). On a phone that never had it, nothing was added.
            if before != claimed, let old = state.claim, old.status >= .joined, old.accepted {
                clearPending(code)
                apply(state)
                return .hadPlan
            }
            // Saved first: the money code reads it when the free month arrives, also after a kill.
            SavedClaim.save(code: claimed, status: (state.claim?.status ?? .added).rawValue, defaults: defaults)
            // A check that runs now is about the code before this one, and so is a tap that waits for its check:
            // no later check of it brings the offers back over this code.
            visit += 1
            if let old = RedeemPending.current(defaults: defaults) { defaults.set(old.at, forKey: Key.checkedTap) }
            offerAgain()
            if before != claimed {
                defaults.removeObject(forKey: Key.claimPhase)
                defaults.removeObject(forKey: Key.claimInWeek)
                defaults.removeObject(forKey: Key.appleTappedAt)
                defaults.set(now(), forKey: Key.claimedAt)
            }
            defaults.set(source.rawValue, forKey: Key.claimSource)
            markWeek()
            redeem = action
            acceptPending(code)
            // One friend counts one time, also when the same code is sent again.
            if counts, before != claimed { usage.referralCodeSource(.init(source)) }
            apply(state)
            if inWeek { return renews ? .added(openAppleNow: true) : .savedForLater }
            return .added(openAppleNow: false)
        case .badCode:
            clearPending(code)
            // The sharer is gone: the saved claim of this code is worth nothing.
            dropSavedClaim(code)
            return .badCode
        case .ownCode:
            clearPending(code)
            return .ownCode
        case .hadPlan:
            clearPending(code)
            // The server will never count this claim, so a locked person gets the normal offers again.
            if money.referralPerson.access == .locked { dropSavedClaim(code) }
            return .hadPlan
        }
    }

    /// The saved claim of this code, while no free month came of it.
    private func dropSavedClaim(_ code: String) {
        guard SavedClaim.current(defaults: defaults)?.code == code, ruleClaim == .added else { return }
        SavedClaim.clear(defaults: defaults)
        defaults.removeObject(forKey: Key.appleTappedAt)
        var state = serverState
        state.claim = nil
        save(state)
        redeem = nil
        changed()
    }

    // MARK: - Apple's page and the way back

    /// "Start my free month" (screen 19), and the free week after "Add".
    func startFreeMonth(source: Entitlements.PaywallSource?) async -> ReferralStartResult {
        let result = await openFreeMonth(source: source)
        switch result {
        case .offline, .busy, .refused: offerFellBack = true
        case .opened, .waitsForWeek: break
        }
        return result
    }

    private func openFreeMonth(source: Entitlements.PaywallSource?) async -> ReferralStartResult {
        guard !forgetting else { return .busy }
        guard isOn else { return .refused(.kept) }
        let run = generation
        guard let code = claimCode else { return .refused(.noCode) }
        // Apple has the offer already: nothing to open, StoreKit is read again.
        if waitsForApple { return await readStoreAgain(source: source) }
        if personType == .freeWeek, !ReferralRules.renews(person) { return .waitsForWeek }
        if redeem == nil {
            isRedeeming = true
            let how = defaults.string(forKey: Key.claimSource).flatMap(ClaimSource.init(rawValue:)) ?? .link
            let result = await claim(code, source: how, savedAt: now(), counts: false)
            isRedeeming = false
            guard !isStale(run) else { return .busy }
            switch result {
            case .offline: return .offline
            case .busy: return .busy
            case .added, .savedForLater: break
            default: return .refused(result)
            }
            // The claim says that Apple has the offer, and this phone did not know: no second page.
            if appleHasOffer {
                if defaults.object(forKey: Key.appleTappedAt) == nil { defaults.set(now(), forKey: Key.appleTappedAt) }
                return await readStoreAgain(source: source)
            }
        }
        guard let action = redeem else { return .busy }
        markWeek()
        RedeemPending.save(source: source, at: now(), defaults: defaults)
        // Apple's page leaves the app: the button spins until the check after the return ends.
        if case .link = action { isRedeeming = true }
        let firstTap = defaults.object(forKey: Key.appleTappedAt) == nil
        if firstTap { defaults.set(now(), forKey: Key.appleTappedAt) }
        guard await openApple(action) else {
            if firstTap { defaults.removeObject(forKey: Key.appleTappedAt) }
            isRedeeming = false
            RedeemPending.clear(defaults: defaults)
            return .busy
        }
        changed()
        // Apple's sheet is inside the app: no return comes after it, so the check is here.
        if case .sheet = action { await pollRedeem() }
        return .opened
    }

    private func readStoreAgain(source: Entitlements.PaywallSource?) async -> ReferralStartResult {
        RedeemPending.save(source: source, at: now(), defaults: defaults)
        await pollRedeem()
        return .opened
    }

    /// The claim, or Apple's page, is the free week's only while the free week runs.
    private func markWeek() {
        if inTrial {
            defaults.set(true, forKey: Key.claimInWeek)
        } else {
            defaults.removeObject(forKey: Key.claimInWeek)
        }
    }

    private final class ServerQuestion {
        var yes = false
        var running: Task<Void, Never>?
    }

    /// One check. An earlier one that was cut off at the limit can still hold the money code: this one waits for it,
    /// at most `redeemLimit`, and then reads StoreKit itself.
    private func pollStoreAndServer() async -> Entitlements.RedeemPoll {
        let start = ContinuousClock.now
        while true {
            let result = await onePoll()
            guard result == .busy, ContinuousClock.now - start < .seconds(redeemLimit) else { return result }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// The money code's check, with our server's question on the side: a server that hangs holds up no read of
    /// StoreKit, and the whole check ends at `redeemLimit`.
    private func onePoll() async -> Entitlements.RedeemPoll {
        let question = ServerQuestion()
        let poll = Task { @MainActor in
            await self.money.pollRedeem { await self.answer(question) }
        }
        // A read of StoreKit that hangs does not end with a cancel, so the wait itself has the limit.
        let result = await Self.within(redeemLimit) { () -> Entitlements.RedeemPoll? in await poll.value }
        if result == nil { poll.cancel() }
        return result ?? .nothing
    }

    /// One question to the server at a time. It gets `redeemServerWait` seconds in each step of the check.
    private func answer(_ question: ServerQuestion) async -> Bool {
        if question.running == nil {
            question.running = Task { @MainActor in
                if await self.serverSaysSet() { question.yes = true }
                question.running = nil
            }
        }
        var waited: TimeInterval = 0
        while question.running != nil, waited < redeemServerWait, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(20))
            waited += 0.02
        }
        return question.yes
    }

    /// After the return: StoreKit and the server, for 15 seconds.
    func pollRedeem() async {
        guard let pending = RedeemPending.current(defaults: defaults),
              now().timeIntervalSince(pending.at) < Entitlements.redeemPendingLifetime else {
            if !polling { isRedeeming = false }
            return
        }
        guard !polling else {
            askedAgain = true
            if leftDuringCheck { cameBack = true }
            // A tap that has no check yet shows something at once.
            if defaults.object(forKey: Key.checkedTap) as? Date != pending.at { isRedeeming = true }
            return
        }
        polling = true
        askedAgain = false
        leftDuringCheck = false
        cameBack = false
        let visitAtStart = visit
        // The button spins for the first check after a tap. A later one runs quietly, so the offer stays usable.
        let first = defaults.object(forKey: Key.checkedTap) as? Date != pending.at
        if first { isRedeeming = true }
        let run = generation
        let result = await pollStoreAndServer()
        polling = false
        // A newer tap came while this check ran: it has its own check, at its own return.
        if !isStale(run), let newer = RedeemPending.current(defaults: defaults), newer.at != pending.at {
            if askedAgain { await pollRedeem() }
            return
        }
        isRedeeming = false
        guard !isStale(run) else { return }
        switch result {
        case .started:
            markStarted()
        case .set:
            if defaults.bool(forKey: Key.claimInWeek), inTrial {
                markSet()
            } else if money.referralPerson.access.isUnlocked, money.referralPerson.access != .unknown {
                markStarted()
            }
        case .nothing:
            // Nothing came of this visit to Apple (refused, or closed). The normal offers come back for this visit of
            // the price screen, and the code stays saved: the next visit offers the free month again, and a month that
            // Apple gives later still opens the app. In the free week there is nothing to fall back to.
            guard first else { break }
            // The app left, or a code came, during this check: it answers for an old visit and does not use up the
            // tap. A return that came during it gets its own full check.
            guard visit == visitAtStart else {
                if cameBack { await pollRedeem() }
                break
            }
            defaults.set(pending.at, forKey: Key.checkedTap)
            if money.referralPerson.access == .locked { offerFellBack = true }
        case .busy:
            // No read of StoreKit: the tap keeps its check.
            break
        }
        changed()
    }

    /// The server read Apple: is the free month set for the free week?
    private func serverSaysSet() async -> Bool {
        guard await sync(askApple: true) == nil, defaults.bool(forKey: Key.claimInWeek), inTrial,
              let claim = serverState.claim else { return false }
        // "Joined" alone is not the offer: the 7 free days are a join too.
        return claim.accepted
    }

    /// `Entitlements.onCodeMonthStarted`: a free month from a code started or extended a plan here.
    private func codeMonthStarted() {
        markStarted()
        guard isOn else { return }
        background = Task { _ = await self.sync(askApple: true) }
    }

    private func markStarted() {
        if let saved = SavedClaim.current(defaults: defaults), saved.status == ReferralClaimStatus.added.rawValue {
            SavedClaim.save(code: saved.code, status: ReferralClaimStatus.joined.rawValue, defaults: defaults)
        }
        defaults.set("started", forKey: Key.claimPhase)
        defaults.removeObject(forKey: Key.addedDue)
        RedeemPending.clear(defaults: defaults)
        redeem = nil
        isRedeeming = false
        changed()
    }

    private func markSet() {
        RedeemPending.clear(defaults: defaults)
        isRedeeming = false
        guard defaults.string(forKey: Key.claimPhase) == nil else { return }
        defaults.set("set", forKey: Key.claimPhase)
        // Screen 39, one time.
        defaults.set(true, forKey: Key.addedDue)
        usage.referralJoined()
        changed()
    }

    /// Screen 39 is up.
    func addedShown() {
        defaults.removeObject(forKey: Key.addedDue)
        changed()
    }

    // MARK: - Sync

    /// `/v1/me`. Nil when it worked.
    @discardableResult
    func sync(make: Bool = false, askApple: Bool = false,
              onlyIf due: (@MainActor () -> Bool)? = nil) async -> ServerFailure? {
        guard !forgetting else { return .busy }
        let run = generation
        let previous = meChain
        let task = Task { @MainActor () -> ServerFailure? in
            _ = await previous?.value
            if let due {
                await self.money.awaitSettled()
                if !due() { return nil }
            }
            return await self.syncNow(make: make, askApple: askApple, run: run)
        }
        meChain = task
        return await task.value
    }

    private func syncNow(make: Bool, askApple: Bool, run: Int) async -> ServerFailure? {
        // The kind and the family flag are right only after StoreKit's first read.
        await money.awaitSettled()
        // With the switch off only an "off" for the messages goes out.
        guard !isStale(run), isOn || push.isOffPending else { return .busy }
        guard let appTx = await readAppTransaction(), !isStale(run) else { return .busy }
        serverCalls += 1
        defer { serverCalls -= 1 }
        // Built when the call starts, so it says what is true now.
        let payload = push.payload
        let seen = seenPaid.map { MeRequest.Seen(joined: serverState.joined, paid: $0) }
        let request = MeRequest(appTx: appTx, kind: ReferralRules.wireKind(money.referralPerson), make: make,
                                askApple: askApple, seen: seen, push: payload)
        do {
            let state = try await client.me(request)
            push.sent(payload)
            defaults.set(now(), forKey: Key.lastSync)
            defaults.removeObject(forKey: Key.resync)
            if let kind = request.kind { defaults.set(kind, forKey: Key.sentKind) }
            apply(state)
            return nil
        } catch {
            return (error as? ServerFailure) ?? .busy
        }
    }

    /// Only for a person who shares, or whose claim is not paid yet.
    private func syncIfDue(gap: TimeInterval) async {
        guard isOn, ownCode != nil || claimStatus.map({ $0 < .paid }) == true else { return }
        await sync(onlyIf: { self.isSyncDue(gap: gap) })
    }

    private func isSyncDue(gap: TimeInterval) -> Bool {
        var gap = gap
        if gap == Self.activeSyncGap, ownCode == nil, isOldClaim { gap = Self.oldClaimSyncGap }
        guard !kindIsNew, let last = defaults.object(forKey: Key.lastSync) as? Date else { return true }
        let age = now().timeIntervalSince(last)
        return age < 0 || age >= gap
    }

    /// A claim that this install has had for `oldClaimAge`. With no saved time the count starts now.
    private var isOldClaim: Bool {
        guard let at = defaults.object(forKey: Key.claimedAt) as? Date else {
            defaults.set(now(), forKey: Key.claimedAt)
            return false
        }
        return now().timeIntervalSince(at) >= Self.oldClaimAge
    }

    /// A new phone: one `/v1/me`, so the code and the months that wait come back.
    private func syncNewPhone() async {
        guard isOn, !defaults.bool(forKey: Key.backSynced), usage.installFact(InstallKind.key) == "back" else { return }
        if await sync() == nil { defaults.set(true, forKey: Key.backSynced) }
    }

    private func save(_ state: ServerState) {
        if let data = try? JSONEncoder().encode(state) { defaults.set(data, forKey: Key.state) }
    }

    private func apply(_ state: ServerState) {
        save(state)
        if state.code != nil || state.claim != nil { defaults.set(true, forKey: Key.usedServer) }
        push.serverHas(address: state.push)
        if let code = state.code { defaults.set(code, forKey: Key.code) } else { defaults.removeObject(forKey: Key.code) }
        if let remote = state.claim, let saved = SavedClaim.current(defaults: defaults), saved.code == remote.code,
           ReferralClaimStatus(rawValue: saved.status).map({ remote.status > $0 }) ?? true {
            SavedClaim.save(code: saved.code, status: remote.status.rawValue, defaults: defaults)
        }
        if state.code != nil {
            // A new phone starts from the server's count, so old friends give no new screen.
            let seen = seenPaid ?? max(0, state.paid - state.reward.friends)
            defaults.set(min(seen, state.paid), forKey: Key.seenPaid)
            usage.referralSharerFacts(joined: state.joined, paid: state.paid, monthsEarned: state.monthsEarned,
                                      monthsUsed: state.monthsUsed)
        }
        if state.reward.status != .ready { defaults.removeObject(forKey: Key.confirmedAt) }
        if let claim = state.claim {
            if claim.status == .paid,
               SavedClaim.current(defaults: defaults) != nil || usage.installFact("referral.joined") != nil {
                usage.referralFirstPaid()
            }
            if claim.accepted, defaults.bool(forKey: Key.claimInWeek), personType == .freeWeek || personType == .friendMonth {
                markSet()
            }
        }
        changed()
    }

    // MARK: - Share

    /// "Share my link". Makes the code at the first tap. With a saved code it works offline.
    func shareTapped(from place: Usage.ReferralPlace) async -> ReferralShareResult {
        usage.referralShareTap(place)
        if let link = ownLink { return .ready(link) }
        guard isOn else { return .busy }
        if let failure = await sync(make: true) { return failure == .offline ? .offline : .busy }
        return ownLink.map { .ready($0) } ?? .busy
    }

    /// The share sheet closed. `activity` is Apple's activity type, nil for a cancel.
    func shareFinished(activity: String?) {
        usage.referralShare(Usage.shareTarget(for: activity, albumType: ""))
        // The question about messages, one time, after the first share sheet.
        if isOn, !push.asked { pushAskDue = true }
    }

    func skipTapped(from place: Usage.ReferralPlace) { usage.referralSkip(place) }

    /// The Friends section or a share screen opened.
    func friendsSectionAppeared() async {
        guard isOn else { return }
        await push.refresh()
        changed()
        await syncIfDue(gap: Self.screenSyncGap)
    }

    func giftRowTapped() { usage.referralSettingsOpened() }
    /// "Enter code" or "Got a link or code?".
    func codeBoxOpened(from place: Usage.ReferralCodePlace) { usage.referralCodeOpen(place) }
    func pasteTapped() { usage.referralPasteTap() }
    /// Screen 23 is up.
    func alreadyHaveShown() { usage.referralHasAppShown() }

    // MARK: - The gift screen

    /// From Empty Bin. The gift screen comes once, after the first one that frees space.
    func binWasEmptied(freedBytes: Int64) {
        guard ReferralRules.giftDue(giftShown: defaults.bool(forKey: Key.giftShown), featureOn: isOn,
                                    freedBytes: freedBytes) else { return }
        defaults.set(true, forKey: Key.giftDue)
        changed()
    }

    /// The gift screen was 0.5 s on the screen.
    func giftScreenShown() {
        guard !defaults.bool(forKey: Key.giftShown) else { return }
        defaults.set(true, forKey: Key.giftShown)
        defaults.removeObject(forKey: Key.giftDue)
        usage.referralGiftShown()
        changed()
    }

    // MARK: - The reward

    /// A reward screen was 0.5 s on the screen. The screen keeps its own copy of the card.
    func rewardShown(_ card: ReferralRewardCard) {
        switch card {
        case .ready(let friends, _):
            usage.referralRewardShown()
            defaults.set(friends, forKey: Key.cardFriends)
        case .waitsFree(let friends, _), .waitsFirstPayment(let friends, _):
            usage.referralRewardWaits()
            defaults.set(friends, forKey: Key.cardFriends)
        }
        defaults.set(serverState.paid, forKey: Key.seenPaid)
        changed()
    }

    /// Screen 29, 35 or 40 closed without a confirm.
    func rewardClosed() { usage.referralRewardClosed() }

    /// Price screen 15 is up. Counts once for each new payment.
    func priceFriendPaidShown() {
        markFriendsSeen()
        let paid = serverState.paid
        guard defaults.object(forKey: Key.paywallPaid) as? Int != paid else { return }
        defaults.set(paid, forKey: Key.paywallPaid)
        usage.referralRewardShown()
    }

    /// The person has seen the friends who paid: no card for them later.
    private func markFriendsSeen() {
        let state = serverState
        let new = state.paid - (seenPaid ?? state.paid)
        if new > 0 { defaults.set(new, forKey: Key.cardFriends) }
        defaults.set(state.paid, forKey: Key.seenPaid)
        changed()
    }

    /// "Confirm with Apple", and "Start my free month" of screen 15. `purchase` is the view's own purchase call.
    func confirm(purchase: @escaping (Product, Set<Product.PurchaseOption>) async throws -> Product.PurchaseResult) async -> ReferralConfirmResult {
        let result = await confirmMonth(purchase: purchase)
        switch result {
        case .offline, .busy, .failed, .notReady: offerFellBack = true
        case .confirmed, .cancelled, .pending: break
        }
        return result
    }

    private func confirmMonth(purchase: @escaping (Product, Set<Product.PurchaseOption>) async throws -> Product.PurchaseResult) async -> ReferralConfirmResult {
        guard !isConfirming else { return .pending }
        guard !forgetting else { return .busy }
        isConfirming = true
        defer { isConfirming = false }
        let run = generation
        await money.awaitSettled()
        // A screen that was up when the switch went off sends nothing.
        guard isOn, ReferralRules.earns(person) else { return .notReady }
        // The server signs by the kind that it has.
        if kindIsNew, let failure = await sync() { return failure == .offline ? .offline : .busy }
        guard let appTx = await readAppTransaction(), !isStale(run) else { return .busy }
        let answer: RewardAnswer
        do {
            serverCalls += 1
            defer { serverCalls -= 1 }
            answer = try await client.reward(appTx: appTx)
        } catch {
            return (error as? ServerFailure) == .offline ? .offline : .busy
        }
        guard case .offer(let offer) = answer else {
            await sync()
            return .notReady
        }
        switch await confirmWithApple(offer, purchase: purchase) {
        case .confirmed:
            guard !isStale(run) else { return .confirmed }
            markFriendsSeen()
            defaults.set(now(), forKey: Key.confirmedAt)
            usage.referralRewardTaken()
            usage.referralRewardMonths(offer.months)
            changed()
            background = Task { _ = await self.sync(askApple: true) }
            return .confirmed
        case .cancelled:
            usage.referralRewardCancelled()
            return .cancelled
        case .pending:
            return .pending
        case .failed:
            return .failed
        }
    }

    private final class ConfirmRun {
        var sheetOpened = false
        var gaveUp = false
    }

    /// The money code's confirm, with a limit on what can hang: the product load before Apple's sheet, and the
    /// read of the plan after it. The sheet itself is the person's, with no limit.
    private func confirmWithApple(_ offer: RewardOffer,
                                  purchase: @escaping (Product, Set<Product.PurchaseOption>) async throws -> Product.PurchaseResult) async -> Entitlements.RewardOutcome {
        let run = ConfirmRun()
        let limit = redeemLimit
        let money = money
        let outcome: Entitlements.RewardOutcome? = await withCheckedContinuation { continuation in
            let first = FirstAnswer(continuation)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(limit))
                guard !run.sheetOpened else { return }
                run.gaveUp = true
                first.give(.failed)
            }
            Task { @MainActor in
                first.give(await money.confirmReward(answer: offer, purchase: purchase, sheetOpens: {
                    if !run.gaveUp { run.sheetOpened = true }
                    return !run.gaveUp
                }, appleAnswered: { said in
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(limit))
                        first.give(said)
                    }
                }))
            }
        }
        return outcome ?? .failed
    }

    // MARK: - Messages

    var pushCanAsk: Bool { isOn && !push.asked }

    /// Screen 43 is up.
    func pushQuestionShown() {
        pushAskDue = false
        push.questionShown()
        changed()
    }

    func answerPushQuestion(yes: Bool) async {
        pushAskDue = false
        await push.answer(yes: yes)
        changed()
    }

    func setPush(on: Bool) async {
        await push.set(on: on)
        changed()
    }

    /// From the app delegate.
    func didRegisterForPush(_ deviceToken: Data) {
        guard isOn else { return }
        background = Task { await self.push.didRegister(deviceToken) }
    }

    /// A tap on a lock screen message (`cloudfull.action`). False for every other kind.
    @discardableResult
    func notificationTapped(action: String) -> Bool {
        switch action {
        case "friendPaid":
            usage.notificationTap(.friendPaid)
        case "friendJoined":
            usage.notificationTap(.friendJoined)
            if isOn, ReferralRules.canShare(person) { route = .share }
        default:
            return false
        }
        background = Task {
            await self.configStore.refresh()
            guard self.isOn else { return }
            await self.sync()
        }
        return true
    }

    // MARK: - Delete my data

    /// The "Delete" button of the alert N11.
    func forgetMe() async -> ReferralForgetResult {
        guard !forgetting else { return .busy }
        forgetting = true
        defer { forgetting = false }
        generation += 1
        redeem = nil
        // Before the call, so a code that waits is not written again after the delete (spec 16).
        let clip = inbox.take()
        let waiting = [Key.pendingCode, Key.pendingSource, Key.pendingSavedAt, Key.olderPending]
            .map { ($0, defaults.object(forKey: $0)) }
        var deleted = false
        // Nothing was deleted: the codes that waited come back.
        defer {
            if !deleted {
                if let clip { inbox.save(code: clip.code, at: clip.savedAt) }
                for (key, value) in waiting where value != nil { defaults.set(value, forKey: key) }
                changed()
            }
        }
        dropPending()
        // A call that runs now can write on the server: it ends first (each one has a 10 s limit).
        var waits = 0
        while serverCalls > 0 {
            guard waits < 300 else { return .busy }
            waits += 1
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return .busy }
        }
        guard let appTx = await readAppTransaction() else { return .busy }
        do {
            try await client.forget(appTx: appTx)
        } catch {
            return (error as? ServerFailure) == .offline ? .offline : .busy
        }
        deleted = true
        push.forget()
        // Kept: the gift and the question were shown, the switch file, and the money code's three lists of Apple
        // transaction ids (`referral.codeOriginalIDs`, `referral.countedCodeIDs`, `referral.joinedCodeIDs`). They
        // stay on the phone and are never sent.
        dropPending()
        for key in [Key.preview, Key.code, Key.state, Key.claimSource, Key.claimPhase, Key.claimInWeek, Key.confirmedAt, Key.giftDue, Key.addedDue,
                    Key.seenPaid, Key.cardFriends, Key.paywallPaid, Key.lastSync, Key.sentKind, Key.appleTappedAt, Key.checkedTap,
                    Key.claimedAt, Key.usedServer, Key.resync] {
            defaults.removeObject(forKey: key)
        }
        SavedClaim.clear(defaults: defaults)
        RedeemPending.clear(defaults: defaults)
        defaults.set(true, forKey: Key.backSynced)
        redeem = nil
        pushAskDue = false
        changed()
        return .done
    }

    /// The copy changed between the test store and the App Store: every value that the other server data made
    /// goes. What the person gave (a code that waits, the wish for messages) stays.
    private func dropServerValues() {
        for key in [Key.code, Key.state, Key.claimSource, Key.claimPhase, Key.claimInWeek, Key.confirmedAt,
                    Key.addedDue, Key.seenPaid, Key.cardFriends, Key.paywallPaid, Key.lastSync, Key.backSynced,
                    Key.sentKind, Key.appleTappedAt, Key.checkedTap, Key.claimedAt, ReferralPush.sentTokenKey] {
            defaults.removeObject(forKey: key)
        }
        // A person with a code or a claim asks one time, so the code and a ready month of this set come back.
        if defaults.bool(forKey: Key.usedServer) { defaults.set(true, forKey: Key.resync) }
        SavedClaim.clear(defaults: defaults)
        RedeemPending.clear(defaults: defaults)
        redeem = nil
        changed()
    }
}

/// The first of two answers wins.
@MainActor
private final class FirstAnswer<T> {
    private var continuation: CheckedContinuation<T?, Never>?
    init(_ continuation: CheckedContinuation<T?, Never>) { self.continuation = continuation }
    func give(_ value: T?) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}

extension Usage.ReferralCodeSource {
    init(_ source: ClaimSource) {
        switch source {
        case .link: self = .link
        case .paste: self = .paste
        case .typed: self = .typed
        }
    }
}
