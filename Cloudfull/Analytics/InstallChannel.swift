//
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import StoreKit

/// Finds where this copy of the app came from and keeps trying when StoreKit
/// cannot answer yet. On the first launch of a new install the AppTransaction
/// read can fail, so a failed read is tried again in the same launch on a
/// bounded schedule. Only a known value (`appStore`, `testFlight`, `debug`)
/// is cached, never `unknown`. The reader and the sleep are injected so a test
/// drives it without StoreKit and without waiting. Compiled in every
/// configuration; only `Usage` decides whether to call it.
@MainActor
final class InstallChannelResolver {
    /// Waits before each retry. The list ends the loop.
    nonisolated static let retrySchedule: [Duration] = [.seconds(2), .seconds(5), .seconds(15), .seconds(30), .seconds(60)]

    /// The app's one resolver, wired to StoreKit and the real clock.
    static let live = InstallChannelResolver(
        read: { await readFromStoreKit() },
        sleep: { duration in try? await Task.sleep(for: duration) }
    )

    /// The channel for a StoreKit environment; anything else is `unknown`.
    static func channel(for environment: AppStore.Environment) -> String {
        if environment == .production { return "appStore" }
        if environment == .sandbox { return "testFlight" }
        if environment == .xcode { return "debug" }
        return "unknown"
    }

    /// Reads `AppTransaction.shared`, which never shows a sign-in sheet (only
    /// `refresh()` can). Returns nil when the read fails or the environment is unknown.
    static func readFromStoreKit() async -> String? {
        guard let result = try? await AppTransaction.shared else { return nil }
        let environment: AppStore.Environment
        switch result {
        case .verified(let transaction): environment = transaction.environment
        case .unverified(let transaction, _): environment = transaction.environment
        }
        let channel = channel(for: environment)
        return channel == "unknown" ? nil : channel
    }

    private let read: () async -> String?
    private let sleep: (Duration) async -> Void
    private let schedule: [Duration]

    /// The known channel once a read has succeeded. Never `unknown`.
    private(set) var cached: String?
    /// The running read-and-retry loop, or nil when none runs.
    private var loop: Task<Void, Never>?

    init(read: @escaping () async -> String?,
         sleep: @escaping (Duration) async -> Void,
         schedule: [Duration] = InstallChannelResolver.retrySchedule) {
        self.read = read
        self.sleep = sleep
        self.schedule = schedule
    }

    /// Hands every value to `write`: the cached known value at once, or `unknown`
    /// when a read fails and then the known value if a later retry succeeds.
    /// At most one loop runs; a start while it runs only writes `unknown`.
    /// Returns the loop so a caller can wait for it, or nil when the value was cached.
    @discardableResult
    func start(write: @escaping (String) -> Void) -> Task<Void, Never>? {
        if let cached { write(cached); return nil }
        if let loop { write("unknown"); return loop }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            if let channel = await self.read() { self.finish(channel, write); return }
            write("unknown")
            for delay in self.schedule {
                await self.sleep(delay)
                if let channel = await self.read() { self.finish(channel, write); return }
            }
            self.loop = nil
        }
        loop = task
        return task
    }

    private func finish(_ channel: String, _ write: (String) -> Void) {
        cached = channel
        loop = nil
        write(channel)
    }
}
