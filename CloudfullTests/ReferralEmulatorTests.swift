//
//  ReferralEmulatorTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// `LiveServerClient` against the referral server's local emulator. It runs only when the address is given,
/// for example `TEST_RUNNER_CLOUDFULL_EMULATOR=http://127.0.0.1:5002 xcodebuild test-without-building ...`.
/// The emulator takes unsigned test data, so each person here is made up.
@Suite("ReferralEmulatorTests", .serialized,
       .enabled(if: ProcessInfo.processInfo.environment["CLOUDFULL_EMULATOR"] != nil))
@MainActor
struct ReferralEmulatorTests {
    private var client: LiveServerClient {
        LiveServerClient(base: URL(string: ProcessInfo.processInfo.environment["CLOUDFULL_EMULATOR"]!)!)
    }

    /// An unsigned `AppTransaction` as Xcode testing makes it.
    private func appTransaction() -> String {
        func part(_ object: [String: Any]) -> String {
            try! JSONSerialization.data(withJSONObject: object).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
        }
        return [part(["alg": "ES256"]),
                part(["receiptType": "Xcode", "bundleId": "com.cloudfull.app", "appAppleId": 6_816_547_769,
                      "appTransactionId": UUID().uuidString, "signedDate": Int(Date().timeIntervalSince1970 * 1000)]),
                "c2ln"].joined(separator: ".")
    }

    @Test("Config, make a code, claim it, sync, reward, push address, delete")
    func walk() async throws {
        let client = client
        #expect(ServerConfig.parse(try await client.config(test: true))?.referral == true)
        #expect(ServerConfig.parse(try await client.config(test: false))?.referral == false)

        let sharer = appTransaction()
        let friend = appTransaction()
        var state = try await client.me(MeRequest(appTx: sharer, kind: "monthly", make: true))
        let code = try #require(state.code)
        #expect(code.hasPrefix("T") && ReferralCode.parse(code) == code)
        #expect(state.url == ReferralCode.link(for: code)?.absoluteString)

        let now = Int(Date().timeIntervalSince1970)
        #expect(try await client.claim(ClaimRequest(appTx: sharer, code: code, source: .typed, savedAt: now)) == .ownCode)
        #expect(try await client.claim(ClaimRequest(appTx: friend, code: "TZZZZZZZ", source: .typed, savedAt: now)) == .badCode)
        guard case .good(let redeem, let claimed) = try await client.claim(
            ClaimRequest(appTx: friend, code: code, source: .link, savedAt: now)) else {
            Issue.record("the claim was refused")
            return
        }
        guard case .sheet(let oneTime) = redeem else {
            Issue.record("test data redeems by a one-time code")
            return
        }
        #expect(!oneTime.isEmpty)
        #expect(claimed.claim == .init(code: code, status: .added))

        let mine = try await client.me(MeRequest(appTx: friend, kind: "none", askApple: true))
        #expect(mine.claim?.code == code && mine.code == nil)

        state = try await client.me(MeRequest(appTx: sharer, kind: "monthly", seen: .init(joined: 0, paid: 0),
                                              push: .init(on: true, token: String(repeating: "ab", count: 32),
                                                          apns: "development")))
        #expect(state.push && state.joined == 0 && state.reward.status != .ready)
        let reward = try await client.reward(appTx: sharer)
        #expect(reward == .refused(.waitsFirstPayment) || reward == .refused(.none))
        state = try await client.me(MeRequest(appTx: sharer, push: .init(on: false)))
        #expect(!state.push)

        try await client.forget(appTx: friend)
        try await client.forget(appTx: sharer)
        state = try await client.me(MeRequest(appTx: sharer))
        #expect(state == ServerState())
    }

    @Test("Data that is not Apple's is refused")
    func notApple() async {
        await #expect(throws: ServerFailure.busy) { _ = try await client.me(MeRequest(appTx: "not.a.token")) }
    }
}
