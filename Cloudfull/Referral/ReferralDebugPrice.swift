//
//  ReferralDebugPrice.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

#if DEBUG
import SwiftUI

/// The referral screens that sit on the price screen or in Settings, with fixed data: no server, no analytics.
/// For the debug argument `-cloudfull-referral=<screen number>` and for pictures. The prices come from StoreKit,
/// so a run without the StoreKit file shows none.
enum ReferralDebugPrice {
    /// The screen with this number of the design, or nil when this file does not draw it. 115 is N7.
    @MainActor
    static func view(for screen: Int) -> AnyView? {
        switch screen {
        case 1, 4, 6: return price(.normal)
        case 15: return price(.friendPaid(friends: 1, months: 1))
        case 19: return price(.codeAdded)
        case 115: return price(.friendPaid(friends: 3, months: 3))
        case 21: return codeSheet(code: "")
        case 24: return codeSheet(code: "K7MWP4XQ", error: ReferralCopy.CodeBox.notFound)
        case 25: return codeSheet(code: "TFAKECDE", error: ReferralCopy.CodeBox.ownCode)
        case 26: return codeSheet(code: "K7MWP4XR", error: ReferralCopy.CodeBox.newPeopleOnly)
        case 27: return codeSheet(code: "K7MWP4XR", error: ReferralCopy.CodeBox.offline)
        case 8: return settings(FriendsRows(gift: true))
        case 14: return settings(FriendsRows(code: true))
        case 31: return settings(FriendsRows(ready: 1, card: .ready(friends: 1, months: 1), gift: true))
        case 38: return settings(FriendsRows(gift: true, code: true))
        case 44: return settings(FriendsRows(gift: true, push: .init(on: true)))
        default: return nil
        }
    }

    @MainActor
    private static func price(_ state: ReferralPriceState) -> AnyView {
        AnyView(PaywallView(source: .keep, preview: PaywallReferral(on: true, state: state), previewBand: "$24"))
    }

    /// The box over the price screen.
    @MainActor
    private static func codeSheet(code: String, error: String? = nil) -> AnyView {
        AnyView(PaywallView(source: .keep, preview: PaywallReferral(on: true, state: .normal), previewBand: "$24")
            .sheet(isPresented: .constant(true)) {
                CodeSheet(request: CodeBoxRequest(code: code), error: error, isPreview: true)
            })
    }

    @MainActor
    private static func settings(_ rows: FriendsRows) -> AnyView {
        AnyView(NavigationStack {
            List { FriendsSectionContent(rows: rows) }
                .navigationTitle(Text("Settings"))
        })
    }
}
#endif
