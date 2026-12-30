//
//  ReferralLayer.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Combine
import SwiftUI
import UIKit

// MARK: - What is up

/// One referral full screen, with its own copy of everything it shows.
enum ReferralScreenItem: Equatable {
    case gift(ReferralShareVariant)
    case share(ReferralShareVariant)
    case alreadyHave
    case reward(ReferralRewardCard)
    case added(price: String)
    case pushAsk

    /// The identity of the view: another screen starts fresh.
    var key: String { String(describing: self) }
}

/// The referral full screen that is up. While one is up the video feed pauses, the streak message waits and no
/// rating is asked, as with the streak screen.
@MainActor
final class ReferralCover: ObservableObject {
    static let shared = ReferralCover()

    @Published private(set) var screen: ReferralScreenItem?
    var isUp: Bool { screen != nil }

    func present(_ screen: ReferralScreenItem) { self.screen = screen }
    func dismiss() { if screen != nil { screen = nil } }

    /// The share screen for this person: from a gift row or a friend message.
    func openShare(store: ReferralStore? = nil) { present(.share((store ?? .shared).shareVariant)) }
}

/// A sky screen of ours is up: the streak screen or a referral screen. The status bar, the video pause, VoiceOver,
/// the start tips and the rating question read this.
@MainActor
final class SkyCover: ObservableObject {
    static let shared = SkyCover()

    @Published private(set) var isUp = false

    init(streak: StreakCover? = nil, referral: ReferralCover? = nil) {
        let streak = streak ?? .shared
        let referral = referral ?? .shared
        streak.$isUp
            .combineLatest(referral.$screen)
            .map { up, screen in up || screen != nil }
            .removeDuplicates()
            .assign(to: &$isUp)
    }
}

// MARK: - The queue

/// What the app is doing now, as the queue of our screens reads it.
struct ReferralCoverMoment {
    var gate: MessageGate
    var streakCoverUp = false
    var streakPillUp = false
    var streakMessageDue = false
    /// The monthly price as StoreKit gives it, when it is loaded.
    var monthlyPrice: String?

    @MainActor
    static func live() -> ReferralCoverMoment {
        let entitlements = Entitlements.shared
        let streakCover = StreakCover.shared
        return ReferralCoverMoment(
            gate: MessageGate.live(),
            streakCoverUp: streakCover.isUp,
            streakPillUp: streakCover.pillUp,
            streakMessageDue: StreakStore.shared.messageForToday != nil,
            monthlyPrice: entitlements.products.first { $0.id == entitlements.offeredMonthlyID }?.priceText)
    }
}

@MainActor
enum ReferralQueue {
    /// The next full screen, or nil. Order: price screen and onboarding (both in the gate), streak message, then
    /// "added", "a friend paid", the gift and the question about messages.
    static func next(store: ReferralStore, cover: ReferralCover, moment: ReferralCoverMoment) -> ReferralScreenItem? {
        var gate = moment.gate
        // "Your free month is added" answers what the person just did in Settings, so it shows there too.
        if store.isAddedDue { gate.onSettingsTab = false }
        guard let kind = store.nextCover(gateClear: gate.isClear, streakCoverUp: moment.streakCoverUp,
                                         streakPillUp: moment.streakPillUp,
                                         streakMessageDue: moment.streakMessageDue, screenUp: cover.isUp)
        else { return nil }
        switch kind {
        case .added: return moment.monthlyPrice.map { .added(price: $0) }
        case .friendPaid: return store.rewardCard.map { .reward($0) }
        case .gift: return .gift(store.shareVariant)
        case .pushAsk: return .pushAsk
        }
    }
}

extension ReferralStore {
    /// A screen of the queue waits for its turn. Only then does the layer look each second.
    var hasScreenDue: Bool { isOn && (isAddedDue || isGiftDue || pushAskDue || rewardCard != nil) }
}

/// All referral full screens, in one root layer. `RootView` draws it above the streak screen's layer. The price
/// screen is a system cover, so it is always above this.
struct ReferralLayer: View {
    @ObservedObject private var store: ReferralStore
    @ObservedObject private var cover: ReferralCover
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Waiting: Equatable {
        let due: Bool
        let active: Bool
    }

    /// A test gives its own store and cover. The app takes the shared ones.
    @MainActor
    init(store: ReferralStore? = nil, cover: ReferralCover? = nil) {
        _store = ObservedObject(wrappedValue: store ?? .shared)
        _cover = ObservedObject(wrappedValue: cover ?? .shared)
    }

    var body: some View {
        ZStack {
            if let screen = cover.screen {
                ReferralScreenHost(screen: screen, onClose: { cover.dismiss() })
                    .id(screen.key)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: cover.screen)
        // With the switch off no screen of ours stays up.
        .onChange(of: store.isOn) { _, on in
            if !on { cover.dismiss() }
        }
        .task(id: Waiting(due: store.hasScreenDue, active: scenePhase == .active)) {
            guard store.hasScreenDue, scenePhase == .active else { return }
            while !Task.isCancelled {
                // The streak of this return is noted first.
                try? await Task.sleep(for: .milliseconds(600))
                if Task.isCancelled { break }
                consider()
                try? await Task.sleep(for: .milliseconds(400))
            }
        }
    }

    private func consider() {
        // A timer does nothing while the app is not in front: no screen is used up where nobody sees it.
        guard ForegroundRule.mayRunNow, !cover.isUp,
              let screen = ReferralQueue.next(store: store, cover: cover, moment: .live()) else { return }
        cover.present(screen)
    }
}

private struct ReferralScreenHost: View {
    let screen: ReferralScreenItem
    let onClose: () -> Void

    var body: some View {
        switch screen {
        case .gift(let variant): GiftScreen(variant: variant, onClose: onClose)
        case .share(let variant): ShareScreen(variant: variant, onClose: onClose)
        case .alreadyHave: AlreadyHaveScreen(onClose: onClose)
        case .reward(let card): RewardScreen(card: card, onClose: onClose)
        case .added(let price): AddedScreen(price: price, onClose: onClose)
        case .pushAsk: PushAskScreen(onClose: onClose)
        }
    }
}

// MARK: - Screens that a link or a message asked for

/// What the app is doing when a route waits.
struct ReferralRouteMoment: Equatable {
    /// The first read of StoreKit finished.
    var factsSettled = true
    var priceUp = false
    /// The price is due and not on the screen yet.
    var priceRising = false
    var onboardingUp = false
    var photosReadable = true
    /// A sheet, or a sky screen of ours.
    var screenBusy = false
}

enum ReferralRouteStep: Equatable {
    case present
    /// Never comes back.
    case drop
    case wait
    /// The code box over the price screen belongs to the price screen.
    case priceScreenHandles
}

enum ReferralRouteRule {
    static func step(_ route: ReferralRoute, _ moment: ReferralRouteMoment) -> ReferralRouteStep {
        switch route {
        case .delete:
            // Apple's alert goes over everything. Only a price on its way would close it again.
            return moment.factsSettled && !moment.priceRising ? .present : .wait
        case .share, .alreadyHave:
            guard moment.factsSettled else { return .wait }
            // Never behind the price screen or the onboarding.
            let covered = moment.priceUp || moment.priceRising || moment.onboardingUp
            if !ReferralRules.mayShow(route, priceScreenUp: covered) || !moment.photosReadable { return .drop }
            return moment.screenBusy ? .wait : .present
        case .codeBox:
            if moment.priceUp { return .priceScreenHandles }
            let blocked = !moment.factsSettled || moment.priceRising || moment.onboardingUp
                || !moment.photosReadable || moment.screenBusy
            return blocked ? .wait : .present
        }
    }
}

extension ReferralRouteMoment {
    @MainActor
    static func live() -> ReferralRouteMoment {
        let entitlements = Entitlements.shared
        let gate = MessageGate.live()
        let up = entitlements.paywallRequest != nil || entitlements.paywallOnScreen
        return ReferralRouteMoment(
            factsSettled: entitlements.firstReadDone,
            priceUp: entitlements.paywallOnScreen,
            priceRising: !entitlements.paywallOnScreen && !gate.onboardingUp && gate.photosReadable
                && (gate.priceWaits || entitlements.paywallRequest != nil),
            onboardingUp: gate.onboardingUp,
            photosReadable: gate.photosReadable,
            screenBusy: (!up && gate.sheetOpen) || SkyCover.shared.isUp)
    }
}

/// Handles `ReferralStore.route` in every state of the app, so `PermissionGateView` holds it.
struct ReferralRouteHost: ViewModifier {
    @ObservedObject private var store = ReferralStore.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var codeBox: CodeBoxRequest?

    private struct Key: Equatable {
        let route: ReferralRoute?
        let active: Bool
    }

    func body(content: Content) -> some View {
        content
            .task(id: Key(route: store.route, active: scenePhase == .active)) {
                guard scenePhase == .active else { return }
                while let route = store.route, !Task.isCancelled {
                    if perform(route) { return }
                    try? await Task.sleep(for: .milliseconds(300))
                }
            }
            // The code box of a link, when no price screen is up (over the price screen it is that screen's own).
            .sheet(item: $codeBox) { request in
                CodeSheet(store: store, request: request)
            }
    }

    /// True when the route is done with.
    private func perform(_ route: ReferralRoute) -> Bool {
        guard ForegroundRule.mayRunNow else { return false }
        switch ReferralRouteRule.step(route, .live()) {
        case .wait, .priceScreenHandles:
            return false
        case .drop:
            store.routeHandled()
            return true
        case .present:
            switch route {
            case .delete:
                guard DeleteLinkAlert.present(store: store) else { return false }
            case .share:
                ReferralCover.shared.openShare(store: store)
            case .alreadyHave:
                ReferralCover.shared.present(.alreadyHave)
            case .codeBox(let code, let hadPlan, let source):
                codeBox = CodeBoxRequest(code: code, hadPlan: hadPlan, filledBy: source)
            }
            store.routeHandled()
            return true
        }
    }
}

// MARK: - "Delete your link?"

/// Apple's normal alert (N11), put on the top screen, so it shows in every state of the app.
@MainActor
enum DeleteLinkAlert {
    static func present(store: ReferralStore) -> Bool {
        guard let top = topController(), !(top is UIAlertController) else { return false }
        top.present(make { Task { await delete(store: store) } }, animated: true)
        return true
    }

    static func make(delete: @escaping () -> Void) -> UIAlertController {
        let alert = UIAlertController(title: ReferralCopy.DeleteLink.title, message: ReferralCopy.DeleteLink.message,
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: ReferralCopy.DeleteLink.cancel, style: .cancel))
        alert.addAction(UIAlertAction(title: ReferralCopy.DeleteLink.delete, style: .destructive) { _ in delete() })
        return alert
    }

    /// The line of the answer when the delete did not work. Nil when it worked.
    static func failureMessage(_ result: ReferralForgetResult) -> String? {
        switch result {
        case .done: return nil
        case .offline: return ReferralCopy.CodeBox.offline
        case .busy: return ReferralCopy.CodeBox.serverProblem
        }
    }

    private static func delete(store: ReferralStore) async {
        guard let message = failureMessage(await store.forgetMe()) else {
            ReferralCover.shared.dismiss()
            return
        }
        // The first alert is still on its way out for a moment.
        for _ in 0..<50 {
            if let top = topController(), !(top is UIAlertController) {
                let alert = UIAlertController(title: message, message: nil, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: PaywallCopy.alertOK, style: .default))
                top.present(alert, animated: true)
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private static func topController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        var top = scene?.keyWindow?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }
}
