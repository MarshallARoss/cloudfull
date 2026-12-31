//
//  LimitedAccessBar.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI
import Photos
import UIKit

/// How many photos and videos the app can see under Limited access (1.3.8). One object feeds the
/// bar above the feed and the "You shared N items" copy on the end and empty states.
@MainActor
final class LimitedItemCount: ObservableObject {
    static let shared = LimitedItemCount()

    @Published private(set) var count: Int?
    /// Counts the visible items. A test replaces it.
    var counter: @Sendable () async -> Int = {
        await Task.detached(priority: .utility) { PHAsset.fetchAssets(with: PHFetchOptions()).count }.value
    }

    init() {}

    func refresh() async {
        let value = await counter()
        if value != count { count = value }
    }
}

/// Opens the app's page in the iOS Settings app. Sets the flag the permission gate reads, so the
/// access the person returns with is recorded (`photoPermissionAfterSettings`).
enum AppSettingsOpener {
    @MainActor static func open() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        PermissionGateView.sentToSettings = true
        UIApplication.shared.open(url)
    }
}

/// The small bar a person with Limited photo access sees above the feed (1.3.8).
/// It says how many items the app can see, and a tap opens the app's page in
/// the iOS Settings app, where the person can give Full Access.
struct LimitedAccessBar: View {
    @ObservedObject private var library = PhotoLibraryService.shared
    @ObservedObject private var items = LimitedItemCount.shared
    @State private var observer: LibraryObserverToken?

    /// The exact owner-approved text. One item is "1 item", else "N items".
    nonisolated static func text(count: Int) -> String {
        // One catalog key with plural variants (one: "item", other: "items") in every language.
        String(localized: "You shared \(count) items. Give Full Access to see everything.")
    }

    /// The count the bar shows, or nil when it is not shown. DEBUG: `-cloudfull-fake-limited-bar` shows it with full
    /// access (for a picture that checks what covers it).
    private var shownCount: Int? {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-cloudfull-fake-limited-bar") { return 12 }
        #endif
        guard library.authStatus == .limited else { return nil }
        return items.count
    }

    var body: some View {
        // The task and the appear hooks sit on this stack, which always exists. A conditional
        // child would not run them while the count is still nil.
        VStack(spacing: 0) {
            if let count = shownCount {
                Button(action: open) {
                    Text(Self.text(count: count))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color.black.opacity(0.65)))
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
                .accessibilityIdentifier("limited_access_bar")
                .onAppear { Usage.shared.limitedBarShown(items: count) }
            }
        }
        .task(id: library.authStatus) {
            guard library.authStatus == .limited else { return }
            await items.refresh()
        }
        .onAppear {
            guard observer == nil else { return }
            observer = library.addLibraryChangeObserver {
                guard library.authStatus == .limited else { return }
                Task { await items.refresh() }
            }
        }
        .onDisappear {
            if let observer { library.removeLibraryChangeObserver(observer) }
            observer = nil
        }
    }

    private func open() {
        Usage.shared.limitedBarTapped()
        AppSettingsOpener.open()
    }
}

/// The copy for an end or an empty state under Limited access (1.3.8): the same words as the
/// bar, with a button to the Settings page. The full-access copy is not changed.
struct LimitedAccessNotice: View {
    @ObservedObject private var items = LimitedItemCount.shared

    var body: some View {
        VStack(spacing: 12) {
            if let count = items.count {
                Text(LimitedAccessBar.text(count: count))
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
            }
            Button("Open Settings") {
                Usage.shared.limitedNoticeTapped()
                AppSettingsOpener.open()
            }
            .buttonStyle(.borderedProminent)
            .tint(.white)
            .foregroundStyle(.black)
            .accessibilityIdentifier("limited_notice_settings")
        }
        .task { await items.refresh() }
    }
}
