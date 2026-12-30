//
//  ShareScreen.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI
import Combine

/// The numbers of the counts card.
struct ReferralCounts: Equatable {
    var joined = 0
    var paid = 0
    var months = 0
}

/// "Share my link": asks for the link, then opens the share sheet with the message. The button waits until the
/// sheet is closed.
@MainActor
final class ReferralSharing: ObservableObject {
    @Published private(set) var busy = false
    @Published var alert: ReferralAlert?
    let coordinator = ShareCoordinator(purgesShareDirectory: false)

    /// `finished` gets true when the link was really shared. It is not called when no sheet opened.
    func share(store: ReferralStore, from place: Usage.ReferralPlace,
               finished: @escaping @MainActor (Bool) -> Void) {
        guard !busy else { return }
        busy = true
        Task { [self] in
            switch await store.shareTapped(from: place) {
            case .ready(let url):
                let opened = coordinator.presentMessage(text: ReferralCopy.Share.message, url: url) { [weak self] activity in
                    self?.busy = false
                    store.shareFinished(activity: activity)
                    finished(activity != nil)
                }
                if !opened { busy = false }
            case .offline:
                busy = false
                alert = ReferralAlert(message: ReferralCopy.CodeBox.offline)
            case .busy:
                busy = false
                alert = ReferralAlert(message: ReferralCopy.CodeBox.serverProblem)
            }
        }
    }
}

extension View {
    /// The share sheet and the alert of a screen with "Share my link".
    func referralSharing(_ sharing: ReferralSharing) -> some View {
        modifier(ReferralSharingModifier(sharing: sharing))
    }
}

private struct ReferralSharingModifier: ViewModifier {
    @ObservedObject var sharing: ReferralSharing

    func body(content: Content) -> some View {
        content
            .overlay {
                ActivityViewControllerHost(coordinator: sharing.coordinator)
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
            .referralAlert($sharing.alert)
    }
}

/// Screens 10, 33, 37 and 42 (with the counts), 12 and 13 (Lifetime, $6.99 and family). Fixed data, no store.
struct ShareScreenView: View {
    let variant: ReferralShareVariant
    /// Nil: no counts card (the gift screen of Lifetime, $6.99 and family).
    let counts: ReferralCounts?
    var busy = false
    var identifier = "referral_share"
    let onSkip: () -> Void
    let onShare: () -> Void

    @Environment(\.onboardingCompact) private var compact

    private var mayGiveOnly: Bool { variant != .monthly }

    var body: some View {
        ReferralScreenScaffold(identifier: identifier) {
            // With three rows the card is tall: a short screen gets a smaller cloud.
            ReferralCloud(width: compact && counts != nil && !mayGiveOnly ? 130 : 170)
            ReferralTitle(text: ReferralCopy.Share.title(for: variant), gift: true)
            ReferralBody(text: ReferralCopy.Share.body(for: variant))
            if let counts {
                CountsCard(joined: counts.joined,
                           paid: mayGiveOnly ? nil : counts.paid,
                           months: mayGiveOnly ? nil : counts.months)
                    // The card is 4 pt wider than the buttons on each side.
                    .padding(.horizontal, -4)
                    .padding(.bottom, 12)
            }
        } buttons: {
            ReferralSecondButton(title: ReferralCopy.Share.skipButton(for: variant), disabled: busy,
                                 identifier: "referral_skip", action: onSkip)
            ReferralMainButton(title: ReferralCopy.Share.shareMyLink, busy: busy,
                               identifier: "referral_share_link", action: onShare)
        }
    }
}

/// What the share screen does when the share sheet closed.
enum ShareScreenNext: Equatable {
    /// The share was cancelled.
    case stay
    case close
    /// Close, then the question about messages (43).
    case closeAndAsk

    static func after(shared: Bool, askDue: Bool) -> ShareScreenNext {
        guard shared else { return .stay }
        return askDue ? .closeAndAsk : .close
    }
}

/// The share screen of the app: opened from the gift row, a link or a message. Every tap on "Share my link" and
/// "Skip" here counts as `settings` (every share screen that is not the gift screen).
struct ShareScreen: View {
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
        let state = store.serverState
        ShareScreenView(variant: variant,
                        counts: ReferralCounts(joined: state.joined, paid: state.paid, months: state.monthsEarned),
                        busy: sharing.busy,
                        onSkip: {
                            store.skipTapped(from: .settings)
                            onClose()
                        },
                        onShare: {
                            sharing.share(store: store, from: .settings) { shared in
                                // A cancel leaves the screen. A question that is due then waits in the queue.
                                let next = ShareScreenNext.after(shared: shared, askDue: store.pushAskDue)
                                guard next != .stay else { return }
                                onClose()
                                if next == .closeAndAsk { ReferralCover.shared.present(.pushAsk) }
                            }
                        })
            .referralSharing(sharing)
            .task { await store.friendsSectionAppeared() }
    }
}
