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

/// The small bar a person with Limited photo access sees above the feed (1.3.8).
/// It says how many items the app can see, and a tap opens the app's page in
/// the iOS Settings app, where the person can give Full Access.
struct LimitedAccessBar: View {
    @ObservedObject private var library = PhotoLibraryService.shared
    @State private var count: Int?
    @State private var observer: LibraryObserverToken?

    /// The exact owner-approved text. One item is "1 item", else "N items".
    nonisolated static func text(count: Int) -> String {
        "You shared \(count) \(count == 1 ? "item" : "items"). Give Full Access to see everything."
    }

    var body: some View {
        Group {
            if library.authStatus == .limited, let count {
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
            count = await Self.visibleCount()
        }
        .onAppear {
            guard observer == nil else { return }
            observer = library.addLibraryChangeObserver {
                guard library.authStatus == .limited else { return }
                Task { count = await Self.visibleCount() }
            }
        }
        .onDisappear {
            if let observer { library.removeLibraryChangeObserver(observer) }
            observer = nil
        }
    }

    /// Photos and videos the app can see. Under Limited access this is the picked set.
    private static func visibleCount() async -> Int {
        await Task.detached(priority: .utility) {
            let result = PHAsset.fetchAssets(with: PHFetchOptions())
            return result.count
        }.value
    }

    private func open() {
        Usage.shared.limitedBarTapped()
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}
