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
    static func channel(for environment: StoreEnvironment) -> String {
        switch environment {
        case .production: return "appStore"
        case .sandbox: return "testFlight"
        case .xcode: return "debug"
        case .other: return "unknown"
        }
    }

    /// Reads `AppTransaction.shared`, which never shows a sign-in sheet (only
    /// `refresh()` can). Returns nil when the read fails or the environment is unknown.
    static func readFromStoreKit() async -> String? {
        guard let result = try? await AppTransaction.shared else { return nil }
        return channelAndNote(LiveStoreFactsSource.facts(from: result))
    }

    /// The channel for the facts of one read. A verified production read also hands the facts to
    /// `note` (the install word, written once per install), because the first read of
    /// `Entitlements` can fail and this retry may be the first answer. Logs nothing.
    @MainActor static func channelAndNote(_ facts: AppTransactionFacts,
                                          note: @MainActor (AppTransactionFacts) -> Void = { InstallKind.note($0) }) -> String? {
        if facts.environment == .production, facts.isVerified { note(facts) }
        let channel = channel(for: facts.environment)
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

    /// The write callback of the latest `start`. Every later value goes here.
    private var latestWrite: ((String) -> Void)?
    /// True once one loop has used every retry in this process. A later
    /// `start` then reads once, with no timed loop.
    private var exhausted = false

    private static let knownChannels: Set<String> = ["appStore", "testFlight", "debug"]

    /// Hands every value to `write`: the cached known value at once, or `unknown`
    /// when a read fails and then the known value if a later retry succeeds.
    /// At most one loop runs; a start while it runs only writes `unknown`.
    /// After one loop used every retry, a later start reads once.
    /// Later values go to the callback of the latest start.
    /// Returns the loop so a caller can wait for it, or nil when the value was cached.
    @discardableResult
    func start(write: @escaping (String) -> Void) -> Task<Void, Never>? {
        latestWrite = write
        if let cached { write(cached); return nil }
        if let loop { write("unknown"); return loop }
        let retries = exhausted ? [] : schedule
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            if await self.attempt() { return }
            self.latestWrite?("unknown")
            for delay in retries {
                await self.sleep(delay)
                if self.cached != nil { self.loop = nil; return }   // an offer answered while asleep
                if await self.attempt() { return }
            }
            if !retries.isEmpty { self.exhausted = true }
            self.loop = nil
        }
        loop = task
        return task
    }

    /// Takes a channel the app already got from StoreKit in this process. A known
    /// value is cached when nothing is cached yet and goes to the latest
    /// callback; a running loop stops at its next step. Never writes `unknown`
    /// and never replaces a cached value.
    func offer(_ channel: String) {
        guard cached == nil, Self.knownChannels.contains(channel) else { return }
        cached = channel
        latestWrite?(channel)
    }

    /// One read. True when the loop is done: the read gave a known value, or an
    /// offer already cached one while the read ran.
    private func attempt() async -> Bool {
        let channel = await read()
        if cached != nil { loop = nil; return true }
        guard let channel else { return false }
        cached = channel
        loop = nil
        latestWrite?(channel)
        return true
    }
}
