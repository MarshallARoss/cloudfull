//
//  PushAskScreen.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// Screen 43, one time after the first share sheet. Fixed data, no store.
struct PushAskScreenView: View {
    /// False for Lifetime, $6.99 and family people.
    var earns = true
    var busy = false
    let onNo: () -> Void
    let onYes: () -> Void

    var body: some View {
        ReferralScreenScaffold(identifier: "referral_push_ask") {
            ReferralCloud(width: 190)
            ReferralTitle(text: ReferralCopy.PushAsk.title)
            ReferralBody(text: ReferralCopy.PushAsk.body(earns: earns))
        } buttons: {
            ReferralSecondButton(title: ReferralCopy.PushAsk.noThanks, disabled: busy,
                                 identifier: "referral_no", action: onNo)
            ReferralMainButton(title: ReferralCopy.PushAsk.yesTellMe, busy: busy,
                               identifier: "referral_yes", action: onYes)
        }
    }
}

struct PushAskScreen: View {
    private let onClose: () -> Void

    @ObservedObject private var store: ReferralStore
    @State private var busy = false

    init(store: ReferralStore? = nil, onClose: @escaping () -> Void) {
        self.store = store ?? .shared
        self.onClose = onClose
    }

    var body: some View {
        PushAskScreenView(earns: ReferralRules.earns(store.person), busy: busy,
                          onNo: { answer(false) }, onYes: { answer(true) })
            .referralSeen { store.pushQuestionShown() }
    }

    private func answer(_ yes: Bool) {
        guard !busy else { return }
        busy = true
        Task {
            // "Yes" waits for Apple's own question.
            await store.answerPushQuestion(yes: yes)
            onClose()
        }
    }
}
