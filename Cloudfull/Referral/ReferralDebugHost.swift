//
//  ReferralDebugHost.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

#if DEBUG
import SwiftUI

/// The reward screen of the DEBUG host. Its swipe works, so a UI test can try it. The buttons do nothing.
private struct DebugRewardScreen: View {
    let card: ReferralRewardCard
    @State private var closed = false

    var body: some View {
        if !closed {
            RewardScreenView(card: card, onConfirm: {}, onGiftRow: {}, onKeepGoing: {}, onSwipeClose: { closed = true })
        }
    }
}

/// DEBUG only: `-cloudfull-referral=<screen number>` shows one screen of the design over the app, with fixed data:
/// no server, no store, no analytics. The numbers of the Settings and price screens are drawn by
/// `ReferralDebugPrice`. The buttons do nothing.
struct ReferralDebugHost: View {
    static let launchArgument = "-cloudfull-referral="
    static let giftDueArgument = "-cloudfull-referral-gift-due"
    static let resetArgument = "-cloudfull-referral-reset"

    /// `-cloudfull-referral-reset`: every saved value of the friend feature goes, and a code of the App Clip, so a
    /// UI test starts clean.
    /// `-cloudfull-referral-gift-due`: at this start the gift screen is due and was not seen. For a run of the real
    /// queue. Called before the store starts.
    static func seed(defaults: UserDefaults = .standard,
                     arguments: [String] = ProcessInfo.processInfo.arguments) {
        if arguments.contains(resetArgument) {
            for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("referral.") {
                defaults.removeObject(forKey: key)
            }
            _ = ReferralInbox.shared.take()
        }
        guard arguments.contains(giftDueArgument) else { return }
        defaults.removeObject(forKey: ReferralStore.Key.giftShown)
        defaults.set(true, forKey: ReferralStore.Key.giftDue)
    }

    private let screen = ReferralDebugHost.requestedScreen

    static let requestedScreen: String? = ProcessInfo.processInfo.arguments
        .first { $0.hasPrefix(ReferralDebugHost.launchArgument) }
        .map { String($0.dropFirst(ReferralDebugHost.launchArgument.count)) }

    /// A sky screen of this file is up (a price screen too): the app around it takes the sky look, as with a real one.
    /// The Settings rows stay dark.
    static var showsFullScreen: Bool {
        guard let requestedScreen else { return false }
        let drawnElsewhere = Int(requestedScreen).map { [8, 14, 31, 38, 44].contains($0) }
        return drawnElsewhere != true
    }

    var body: some View {
        if let screen {
            Self.view(for: screen)
        }
    }

    @MainActor
    static func view(for screen: String) -> AnyView? {
        func share(_ joined: Int, _ paid: Int, _ months: Int) -> AnyView {
            AnyView(ShareScreenView(variant: .monthly, counts: .init(joined: joined, paid: paid, months: months),
                                    onSkip: {}, onShare: {}))
        }
        func give(_ variant: ReferralShareVariant) -> AnyView {
            AnyView(ShareScreenView(variant: variant, counts: .init(joined: 2), onSkip: {}, onShare: {}))
        }
        func reward(_ card: ReferralRewardCard) -> AnyView {
            AnyView(DebugRewardScreen(card: card))
        }
        switch screen {
        case "3", "7": return AnyView(GiftScreenView(variant: .monthly, onSkip: {}, onShare: {}))
        case "10": return share(2, 1, 1)
        case "12": return give(.owner)
        case "13": return give(.family)
        case "23": return AnyView(AlreadyHaveScreenView(earns: true, onGiftRow: {}, onKeepGoing: {}))
        case "29", "40": return reward(.ready(friends: 1, months: 1))
        case "33": return share(1, 0, 0)
        case "35": return reward(.ready(friends: 3, months: 3))
        case "37": return share(5, 3, 3)
        case "39": return AnyView(AddedScreenView(price: "$1", onKeepGoing: {}))
        case "41": return reward(.waitsFree(friends: 1, months: 1))
        case "41b", "N1": return reward(.waitsFirstPayment(friends: 1, months: 1))
        case "42": return share(3, 3, 3)
        case "43": return AnyView(PushAskScreenView(onNo: {}, onYes: {}))
        case "43L": return AnyView(PushAskScreenView(earns: false, onNo: {}, onYes: {}))
        case "N2": return reward(.waitsFirstPayment(friends: 3, months: 3))
        case "N3": return reward(.waitsFree(friends: 3, months: 3))
        default: return Int(screen).flatMap { ReferralDebugPrice.view(for: $0) }
        }
    }
}
#endif
