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
    /// The person turned the messages off on this phone.
    static let turnedOffKey = "referral.pushTurnedOff"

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
    private var token: String?
    /// Set by the store: sends the address (or "off") with `/v1/me`.
    var send: (@MainActor () async -> Void)?

    init(system: ReferralPushSystem, defaults: UserDefaults, usage: Usage) {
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

    /// The server says that it has an address. After "off" on this phone it must not, so "off" goes again.
    func serverHas(address: Bool) {
        if address, !isOn, defaults.bool(forKey: Self.turnedOffKey) { defaults.set(true, forKey: Self.offPendingKey) }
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
            defaults.set(true, forKey: Self.turnedOffKey)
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
        token = deviceToken.map { String(format: "%02x", $0) }.joined()
        await send?()
    }

    /// "Delete my data": off, with nothing to send. `asked` stays.
    func forget() {
        if isOn { system.unregister() }
        token = nil
        isOn = false
        defaults.removeObject(forKey: Self.onKey)
        defaults.removeObject(forKey: Self.offPendingKey)
        defaults.removeObject(forKey: Self.turnedOffKey)
    }
}
