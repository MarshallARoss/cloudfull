//
//  RewardScreen.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI
import StoreKit

/// Screens 29, 35, 40 (ready), 41 (a free month runs) and 41b (not paid yet). Fixed data, no store.
/// There is no close button: a swipe down closes, and so does the VoiceOver escape gesture.
struct RewardScreenView: View {
    let card: ReferralRewardCard
    var earns = true
    var busy = false
    let onConfirm: () -> Void
    let onGiftRow: () -> Void
    /// "Keep going" of 41 and 41b.
    let onKeepGoing: () -> Void
    let onSwipeClose: () -> Void

    /// Content that scrolls keeps its own swipe, except a pull down that starts at its top.
    @State var scrolls = false
    @State private var atTop = true
    /// Where the content was when the drag began.
    @State private var startedAtTop: Bool?

    private struct Scroll: Equatable {
        let scrolls: Bool
        let atTop: Bool
    }

    private var isReady: Bool {
        if case .ready = card { return true }
        return false
    }

    var body: some View {
        ReferralScreenScaffold(identifier: "referral_reward") {
            ReferralCloud(width: 190)
            ReferralTitle(text: ReferralCopy.Reward.title(for: card))
            ReferralBody(text: ReferralCopy.Reward.body(for: card))
            GiftRow(title: ReferralCopy.giftRow(earns: earns), action: onGiftRow)
                .padding(.horizontal, -4)
                .padding(.top, 8)
                .disabled(busy)
        } buttons: {
            if isReady {
                ReferralMainButton(title: ReferralCopy.Reward.confirmWithApple, busy: busy,
                                   identifier: "referral_confirm", action: onConfirm)
            } else {
                ReferralMainButton(title: ReferralCopy.keepGoing, identifier: "referral_keep_going",
                                   action: onKeepGoing)
            }
        }
        .onScrollGeometryChange(for: Scroll.self) { geometry in
            Scroll(scrolls: geometry.contentSize.height
                    > geometry.containerSize.height - geometry.contentInsets.top - geometry.contentInsets.bottom + 1,
                   atTop: geometry.contentOffset.y + geometry.contentInsets.top <= 1)
        } action: { _, value in
            scrolls = value.scrolls
            atTop = value.atTop
        }
        .simultaneousGesture(DragGesture(minimumDistance: 30)
            .onChanged { _ in
                if startedAtTop == nil { startedAtTop = atTop }
            }
            .onEnded { drag in
                let fromTop = startedAtTop ?? atTop
                startedAtTop = nil
                if RewardSwipe.closes(drag.translation, scrolls: scrolls, startedAtTop: fromTop, busy: busy) {
                    onSwipeClose()
                }
            })
        .accessibilityAction(.escape) { if !busy { onSwipeClose() } }
    }
}

/// When a drag closes the reward screen.
enum RewardSwipe {
    static let distance: CGFloat = 120

    static func closes(_ translation: CGSize, scrolls: Bool, startedAtTop: Bool = false, busy: Bool) -> Bool {
        (!scrolls || startedAtTop) && !busy && translation.height > distance
            && translation.height > abs(translation.width)
    }
}

/// The screen for a friend who paid. It keeps its own copy of the card, because the store's card goes away once
/// the screen was seen.
struct RewardScreen: View {
    private let card: ReferralRewardCard
    private let onClose: () -> Void

    @ObservedObject private var store: ReferralStore
    @Environment(\.purchase) private var purchase
    @State private var counted = false
    @State private var confirming = false
    @State private var alert: ReferralAlert?

    init(card: ReferralRewardCard, store: ReferralStore? = nil, onClose: @escaping () -> Void) {
        self.card = card
        self.store = store ?? .shared
        self.onClose = onClose
    }

    private var isReady: Bool {
        if case .ready = card { return true }
        return false
    }

    var body: some View {
        RewardScreenView(card: card, earns: ReferralRules.earns(store.person),
                         busy: confirming || store.isConfirming,
                         onConfirm: confirm,
                         onGiftRow: {
                             close()
                             ReferralCover.shared.openShare()
                         },
                         onKeepGoing: close,
                         onSwipeClose: close)
            .referralSeen(count)
            .referralAlert($alert)
    }

    private func count() {
        guard !counted else { return }
        counted = true
        store.rewardShown(card)
    }

    /// Closed with no confirm.
    private func close() {
        count()
        if isReady { store.rewardClosed() }
        onClose()
    }

    private func confirm() {
        guard !confirming else { return }
        confirming = true
        count()
        Task {
            let result = await store.confirm { try await purchase($0, options: $1) }
            confirming = false
            switch result {
            case .confirmed, .cancelled, .pending, .notReady:
                // Not confirmed: the Settings row "Your free month is ready" stays.
                onClose()
            case .offline:
                alert = ReferralAlert(message: ReferralCopy.CodeBox.offline)
            case .busy, .failed:
                alert = ReferralAlert(message: ReferralCopy.CodeBox.serverProblem)
            }
        }
    }
}
