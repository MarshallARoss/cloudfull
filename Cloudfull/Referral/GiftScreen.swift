//
//  GiftScreen.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// Screens 3 and 7. Lifetime, $6.99 and family people get their own words (12 and 13) with no counts card.
/// Fixed data, no store.
struct GiftScreenView: View {
    let variant: ReferralShareVariant
    var busy = false
    let onSkip: () -> Void
    let onShare: () -> Void

    @Environment(\.onboardingCompact) private var compact

    var body: some View {
        if variant == .monthly {
            ReferralScreenScaffold(identifier: "referral_gift") {
                GiftBox(width: compact ? 200 : 260)
                    .padding(.bottom, compact ? 12 : 22)
                ReferralTitle(text: ReferralCopy.Share.title, gift: true)
                ReferralBody(text: ReferralCopy.Share.body)
            } buttons: {
                ReferralSecondButton(title: ReferralCopy.Share.skipFreeMoney, disabled: busy,
                                     identifier: "referral_skip", action: onSkip)
                ReferralMainButton(title: ReferralCopy.Share.shareMyLink, busy: busy,
                                   identifier: "referral_share_link", action: onShare)
            }
        } else {
            ShareScreenView(variant: variant, counts: nil, busy: busy, identifier: "referral_gift",
                            onSkip: onSkip, onShare: onShare)
        }
    }
}

/// The gift screen after the first Empty Bin.
struct GiftScreen: View {
    private let variant: ReferralShareVariant
    private let onClose: () -> Void

    @ObservedObject private var store: ReferralStore
    @StateObject private var sharing = ReferralSharing()

    init(variant: ReferralShareVariant, store: ReferralStore? = nil, onClose: @escaping () -> Void) {
        self.variant = variant
        self.store = store ?? .shared
        self.onClose = onClose
    }

    var body: some View {
        GiftScreenView(variant: variant, busy: sharing.busy,
                       onSkip: {
                           // A tap before 0.5 s counts the screen as seen too, so it does not come back.
                           store.giftScreenShown()
                           store.skipTapped(from: .gift)
                           onClose()
                       },
                       onShare: {
                           store.giftScreenShown()
                           sharing.share(store: store, from: .gift) { shared in
                               if store.pushAskDue {
                                   onClose()
                                   ReferralCover.shared.present(.pushAsk)
                               } else if shared {
                                   onClose()
                               }
                           }
                       })
            .referralSharing(sharing)
            .referralSeen { store.giftScreenShown() }
    }
}
