//
//  ReferralPush.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation
import Combine
import UIKit
import UserNotifications

/// What the friend messages need from iOS. The app uses the real calls. A test passes a fake.
@MainActor
protocol ReferralPushSystem: AnyObject {
    func authorizationStatus() async -> UNAuthorizationStatus
    func requestAuthorization() async -> Bool
    func register()
    func unregister()
}

@MainActor
final class SystemReferralPush: ReferralPushSystem {
    func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
    func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }
    func register() { UIApplication.shared.registerForRemoteNotifications() }
    func unregister() { UIApplication.shared.unregisterForRemoteNotifications() }
}

/// The messages about friends: the question (screen 43), the switch (44) and the address that the server gets.
/// iOS permission alone is not consent: the address goes out only after "Yes, tell me" or the switch.
@MainActor
final class ReferralPush: ObservableObject {
    static let askedKey = "referral.pushAsked"
    static let onKey = "referral.pushOn"
    /// The server still has to hear "off".
    static let offPendingKey = "referral.pushOffPending"
    /// When the person turned the messages off on this phone (seconds since 1970).
    static let turnedOffKey = "referral.pushTurnedOff"
    /// The token that the server took.
    static let sentTokenKey = "referral.pushSentToken"
    /// "Off" is repeated only this long after the tap, so it cannot delete the address of another phone for ever.
    static let offRepeatTime: TimeInterval = 600

    #if DEBUG
    static let apns = "development"
    #else
    static let apns = "production"
    #endif

    /// The person's wish.
    @Published private(set) var isOn: Bool
    /// The question was shown one time.
    @Published private(set) var asked: Bool
    @Published private(set) var authorization: UNAuthorizationStatus = .notDetermined

    private let system: ReferralPushSystem
    private let defaults: UserDefaults
    private let usage: Usage
    private let now: () -> Date
    private var token: String?
    /// Set by the store: sends the address (or "off") with `/v1/me`.
    var send: (@MainActor () async -> Void)?
    /// Set by the store: the same, only when the 15 minute rule says so.
    var sendWhenDue: (@MainActor () async -> Void)?

    init(system: ReferralPushSystem, defaults: UserDefaults, usage: Usage, now: @escaping () -> Date = Date.init) {
        self.now = now
        self.system = system
        self.defaults = defaults
        self.usage = usage
        isOn = defaults.bool(forKey: Self.onKey)
        asked = defaults.bool(forKey: Self.askedKey)
    }

    var isDenied: Bool { authorization == .denied }
    /// What the Settings switch shows. While iOS denies, it shows off, though the wish is kept.
    var switchShowsOn: Bool { isOn && !isDenied }
    private var isAllowed: Bool {
        authorization == .authorized || authorization == .provisional || authorization == .ephemeral
    }

    /// "Off" still has to reach the server.
    var isOffPending: Bool { defaults.bool(forKey: Self.offPendingKey) }

    /// What the server says about an address. Soon after "off" on this phone it must have none, so "off" goes
    /// again. While on, a server with none gets the token again.
    func serverHas(address: Bool) {
        if isOn {
            if !address { defaults.removeObject(forKey: Self.sentTokenKey) }
        } else if address, let off = defaults.object(forKey: Self.turnedOffKey) as? Double {
            let age = now().timeIntervalSince1970 - off
            if age >= 0, age < Self.offRepeatTime { defaults.set(true, forKey: Self.offPendingKey) }
        }
    }

    /// The `push` field of `/v1/me`, or nil.
    var payload: MeRequest.Push? {
        if defaults.bool(forKey: Self.offPendingKey) { return .init(on: false) }
        guard isOn, let token else { return nil }
        return .init(on: true, token: token, apns: Self.apns)
    }

    /// The server took this payload.
    func sent(_ payload: MeRequest.Push?) {
        if payload?.on == false, !isOn { defaults.removeObject(forKey: Self.offPendingKey) }
        if payload?.on == true, isOn { defaults.set(payload?.token, forKey: Self.sentTokenKey) }
    }

    /// At launch and at each return: reads iOS and, while on, asks for the address again. Never asks the person.
    func refresh() async {
        authorization = await system.authorizationStatus()
        if isOn, isAllowed { system.register() }
    }

    /// Screen 43 is up.
    func questionShown() {
        guard !asked else { return }
        asked = true
        defaults.set(true, forKey: Self.askedKey)
        usage.referralPush(.asked)
    }

    /// "Yes, tell me" or "No thanks".
    func answer(yes: Bool) async {
        questionShown()
        usage.referralPush(yes ? .yes : .no)
        if yes { await enable() }
    }

    /// The switch in Settings.
    func set(on: Bool) async {
        if on {
            await enable()
        } else if isOn {
            usage.referralPush(.off)
            isOn = false
            defaults.set(false, forKey: Self.onKey)
            defaults.set(true, forKey: Self.offPendingKey)
            defaults.set(now().timeIntervalSince1970, forKey: Self.turnedOffKey)
            defaults.removeObject(forKey: Self.sentTokenKey)
            system.unregister()
            token = nil
            await send?()
        }
    }

    private func enable() async {
        authorization = await system.authorizationStatus()
        if authorization == .notDetermined {
            let granted = await system.requestAuthorization()
            usage.notificationPermissionAnswered(granted: granted)
            authorization = await system.authorizationStatus()
        }
        isOn = true
        defaults.set(true, forKey: Self.onKey)
        defaults.removeObject(forKey: Self.offPendingKey)
        defaults.removeObject(forKey: Self.turnedOffKey)
        if isAllowed { system.register() }
    }

    /// From `didRegisterForRemoteNotificationsWithDeviceToken`.
    func didRegister(_ deviceToken: Data) async {
        guard isOn else { return }
        let new = deviceToken.map { String(format: "%02x", $0) }.joined()
        token = new
        if defaults.string(forKey: Self.sentTokenKey) != new {
            await send?()
        } else {
            await sendWhenDue?()
        }
    }

    /// "Delete my data": off, with nothing to send. `asked` stays.
    func forget() {
        if isOn { system.unregister() }
        token = nil
        isOn = false
        defaults.removeObject(forKey: Self.onKey)
        defaults.removeObject(forKey: Self.offPendingKey)
        defaults.removeObject(forKey: Self.turnedOffKey)
        defaults.removeObject(forKey: Self.sentTokenKey)
    }
}
