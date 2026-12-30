//
//  AlreadyHaveScreen.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// Screen 23: a person who has Cloudfull tapped a friend's link. Fixed data, no store.
struct AlreadyHaveScreenView: View {
    /// False for Lifetime, $6.99 and family people: the gift row names only the friend's month.
    let earns: Bool
    let onGiftRow: () -> Void
    let onKeepGoing: () -> Void

    var body: some View {
        ReferralScreenScaffold(identifier: "referral_already") {
            ReferralCloud(width: 190)
            ReferralTitle(text: ReferralCopy.AlreadyHave.title)
            ReferralBody(text: ReferralCopy.AlreadyHave.body)
            GiftRow(title: ReferralCopy.giftRow(earns: earns), action: onGiftRow)
                .padding(.horizontal, -4)
                .padding(.top, 8)
        } buttons: {
            ReferralMainButton(title: ReferralCopy.keepGoing, identifier: "referral_keep_going", action: onKeepGoing)
        }
    }
}

struct AlreadyHaveScreen: View {
    private let onClose: () -> Void

    @ObservedObject private var store: ReferralStore
    @State private var counted = false

    init(store: ReferralStore? = nil, onClose: @escaping () -> Void) {
        self.store = store ?? .shared
        self.onClose = onClose
    }

    var body: some View {
        AlreadyHaveScreenView(earns: ReferralRules.earns(store.person),
                              onGiftRow: {
                                  count()
                                  onClose()
                                  ReferralCover.shared.openShare()
                              },
                              onKeepGoing: {
                                  count()
                                  onClose()
                              })
            .referralSeen(count)
    }

    private func count() {
        guard !counted else { return }
        counted = true
        store.alreadyHaveShown()
    }
}
