//
//  AddedScreen.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// Screen 39: the free month is set in the free week. Fixed data, no store.
struct AddedScreenView: View {
    /// The monthly price as StoreKit gives it.
    let price: String
    let onKeepGoing: () -> Void

    var body: some View {
        ReferralScreenScaffold(identifier: "referral_added") {
            ReferralCloud(width: 190)
            ReferralTitle(text: ReferralCopy.Added.title)
            ReferralBody(text: ReferralCopy.Added.body(price: price))
        } buttons: {
            ReferralMainButton(title: ReferralCopy.keepGoing, identifier: "referral_keep_going", action: onKeepGoing)
        }
    }
}

struct AddedScreen: View {
    private let price: String
    private let onClose: () -> Void

    @ObservedObject private var store: ReferralStore

    init(price: String, store: ReferralStore? = nil, onClose: @escaping () -> Void) {
        self.price = price
        self.store = store ?? .shared
        self.onClose = onClose
    }

    var body: some View {
        AddedScreenView(price: price) {
            store.addedShown()
            onClose()
        }
        .referralSeen { store.addedShown() }
    }
}
