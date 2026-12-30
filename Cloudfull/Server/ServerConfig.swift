//
//  ServerConfig.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import CryptoKit

/// The on and off switches of `config/v1.json`. With no good answer everything is off.
struct ServerConfig: Equatable {
    var referral = false
    /// A person in the 7 free days may add a code.
    var trialCode = false
    /// SHA-256 values (hex) of codes that turn the feature on for one install.
    var preview: [String] = []

    static let off = ServerConfig()

    /// Nil when the data is not a switch file. Fields that this build does not know are ignored here and stay
    /// in the saved data.
    static func parse(_ data: Data) -> ServerConfig? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let referral = object["referral"] as? Bool else { return nil }
        return ServerConfig(referral: referral,
                            trialCode: object["trialCode"] as? Bool ?? false,
                            preview: object["preview"] as? [String] ?? [])
    }

    static func hash(_ code: String) -> String {
        SHA256.hash(data: Data(code.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func isPreview(_ code: String) -> Bool {
        let wanted = Self.hash(code)
        return preview.contains { $0.lowercased() == wanted }
    }
}

/// Reads the switches, keeps the last good answer, and says when to read again. A good answer holds for 12
/// hours. A failed read is tried again at the next chance.
@MainActor
final class ServerConfigStore {
    static let dataKey = "referral.config"
    static let atKey = "referral.configAt"
    static let testKey = "referral.configTest"
    static let goodLifetime: TimeInterval = 12 * 3600

    private let client: ServerClient
    private let defaults: UserDefaults
    private let now: () -> Date
    /// True in the sandbox, TestFlight and Xcode: they read `v1-test.json`. Nil when StoreKit does not say.
    private let isTest: () async -> Bool?
    /// This copy reads the other data set than before (TestFlight, then the App Store copy).
    var onDataSetChanged: (() -> Void)?
    /// DEBUG `-cloudfull-referral-on`: both switches on, no read.
    private let forcedOn: Bool
    private(set) var lastReadFailed = false
    private var running: Task<Void, Never>?

    init(client: ServerClient, defaults: UserDefaults, now: @escaping () -> Date, forcedOn: Bool = false,
         isTest: @escaping () async -> Bool?) {
        self.client = client
        self.defaults = defaults
        self.now = now
        self.forcedOn = forcedOn
        self.isTest = isTest
    }

    /// The last good answer, else everything off.
    var current: ServerConfig {
        if forcedOn { return ServerConfig(referral: true, trialCode: true, preview: saved?.preview ?? []) }
        return saved ?? .off
    }

    private var saved: ServerConfig? { defaults.data(forKey: Self.dataKey).flatMap(ServerConfig.parse) }

    private var lastGoodAt: Date? { defaults.object(forKey: Self.atKey) as? Date }

    func isDue(test: Bool, force: Bool) -> Bool {
        if force || lastReadFailed { return true }
        guard let lastGoodAt, defaults.bool(forKey: Self.testKey) == test else { return true }
        let age = now().timeIntervalSince(lastGoodAt)
        return age >= Self.goodLifetime || age < 0
    }

    /// Reads when due. `force` reads also inside the 12 hours. One read at a time.
    func refresh(force: Bool = false) async {
        if let running {
            await running.value
            if !force { return }
        }
        let task = Task { @MainActor in await read(force: force) }
        running = task
        await task.value
        running = nil
    }

    private func read(force: Bool) async {
        guard let test = await isTest() else {
            lastReadFailed = true
            return
        }
        // A switch file of the other kind (TestFlight, then the App Store copy) does not count.
        if defaults.object(forKey: Self.testKey) != nil, defaults.bool(forKey: Self.testKey) != test {
            defaults.removeObject(forKey: Self.dataKey)
            defaults.removeObject(forKey: Self.atKey)
            // Saved now, so a read that fails does not drop the values of this data set again.
            defaults.set(test, forKey: Self.testKey)
            onDataSetChanged?()
        }
        // Forced on: no read, but the kind is saved, so a later App Store copy drops the test values.
        if forcedOn {
            lastReadFailed = false
            defaults.set(test, forKey: Self.testKey)
            return
        }
        guard isDue(test: test, force: force) else { return }
        guard let data = try? await client.config(test: test), ServerConfig.parse(data) != nil else {
            lastReadFailed = true
            return
        }
        lastReadFailed = false
        defaults.set(data, forKey: Self.dataKey)
        defaults.set(now(), forKey: Self.atKey)
        defaults.set(test, forKey: Self.testKey)
    }
}
