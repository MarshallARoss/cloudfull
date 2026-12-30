//
//  FriendsSection.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI
import UIKit

/// What a row of the Friends section opens. `SettingsView` presents it.
enum FriendsDestination: Equatable {
    case share
    case reward(ReferralRewardCard)
    case code
}

/// What the Friends section shows. A row with no reason to show is not there.
struct FriendsRows: Equatable {
    struct Push: Equatable {
        var on = false
        /// iOS does not allow messages: the way to iOS Settings shows under the switch.
        var denied = false
    }

    /// The months that are ready to confirm, and the card of the row that says so.
    var ready: Int?
    var card: ReferralRewardCard?
    var gift = false
    /// False for Lifetime, the old price and family: the gift row says "Give a friend 1 month free".
    var earns = true
    var code = false
    var push: Push?

    var isEmpty: Bool { ready == nil && !gift && !code && push == nil }
}

/// Settings, section "Friends" (8, 9, 14, 31, 38, 44). It is not there when no row has a reason to show, so with
/// the feature off Settings is as before.
struct FriendsSection: View {
    @ObservedObject var store: ReferralStore
    @ObservedObject private var push: ReferralPush
    let open: (FriendsDestination) -> Void

    @Environment(\.scenePhase) private var scenePhase

    init(store: ReferralStore, open: @escaping (FriendsDestination) -> Void) {
        self.store = store
        _push = ObservedObject(wrappedValue: store.push)
        self.open = open
    }

    var rows: FriendsRows {
        guard store.isOn else { return FriendsRows() }
        let card = store.rowCard
        return FriendsRows(
            ready: card == nil ? nil : store.readyMonths,
            card: card,
            gift: store.showsGiftRow,
            earns: ReferralRules.earns(store.person),
            code: store.showsCodeRow,
            push: store.showsPushSwitch ? .init(on: push.switchShowsOn, denied: push.isDenied) : nil)
    }

    var body: some View {
        let rows = rows
        if !rows.isEmpty {
            FriendsSectionContent(
                rows: rows,
                onReady: { card in open(.reward(card)) },
                onGift: {
                    store.giftRowTapped()
                    open(.share)
                },
                onCode: {
                    store.codeBoxOpened(from: .settings)
                    open(.code)
                },
                onPush: { on in Task { await store.setPush(on: on) } })
            .task { await store.friendsSectionAppeared() }
            // Back from the iOS Settings app: the switch shows what iOS allows now.
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await store.friendsSectionAppeared() } }
            }
        }
    }
}

private extension View {
    /// In the pictures the line between two rows starts where the row's content starts, not after its icon.
    func friendsSeparator() -> some View {
        alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }
}

/// The rows, with fixed data and no store.
struct FriendsSectionContent: View {
    let rows: FriendsRows
    var onReady: (ReferralRewardCard) -> Void = { _ in }
    var onGift: () -> Void = {}
    var onCode: () -> Void = {}
    var onPush: (Bool) -> Void = { _ in }

    /// The check mark is 22 pt in the pictures.
    @ScaledMetric(relativeTo: .body) private var checkSize: CGFloat = 22

    var body: some View {
        Section {
            if let months = rows.ready, let card = rows.card {
                Button { onReady(card) } label: { readyRow(months: months) }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("referral_friends_ready")
                .friendsSeparator()
            }
            if rows.gift {
                Button(action: onGift) {
                    row(symbol: "gift", title: ReferralCopy.giftRow(earns: rows.earns))
                }
                .foregroundStyle(.primary)
                .accessibilityIdentifier("referral_settings_gift")
                .friendsSeparator()
            }
            if rows.code {
                Button(action: onCode) {
                    row(symbol: "link", title: ReferralCopy.Friends.codeRow)
                }
                .foregroundStyle(.primary)
                .accessibilityIdentifier("referral_settings_code")
                .friendsSeparator()
            }
            if let push = rows.push {
                Toggle(isOn: Binding(get: { push.on }, set: onPush)) {
                    oneLine(ReferralCopy.Friends.tellMe)
                }
                .accessibilityIdentifier("referral_settings_push")
                .friendsSeparator()
                if push.denied {
                    Button(ReferralCopy.Friends.notificationsOff) {
                        Usage.shared.settingsOpenIOSSettingsTapped()
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    .accessibilityIdentifier("referral_settings_open_ios_settings")
                }
            }
        } header: {
            Text(ReferralCopy.Friends.header)
                .accessibilityIdentifier("referral_friends_header")
        }
    }

    private func oneLine(_ title: String) -> some View {
        Text(title).lineLimit(1).minimumScaleFactor(0.75)
    }

    private func row(symbol: String, title: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .fontWeight(.semibold)
                .foregroundStyle(OnboardingStyle.sky)
                .frame(width: 24)
                .accessibilityHidden(true)
            oneLine(title)
            Spacer(minLength: 4)
            chevron
        }
        .contentShape(Rectangle())
    }

    private func readyRow(months: Int) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .resizable()
                .scaledToFit()
                .frame(width: checkSize, height: checkSize)
                .symbolRenderingMode(.palette)
                .foregroundStyle(OnboardingStyle.navy, OnboardingStyle.sky)
                .frame(width: 24)
                .accessibilityHidden(true)
            oneLine(ReferralCopy.Friends.readyRow(months: months))
            Spacer(minLength: 4)
            chevron
        }
        .contentShape(Rectangle())
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }
}
