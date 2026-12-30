//
//  FakeServerClient.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

#if DEBUG
import Foundation

/// A server inside the app, for tests and for `-cloudfull-server=fake`. Set the answers, read the calls.
/// Set `failure` to make every call fail.
@MainActor
final class FakeServerClient: ServerClient {
    var failure: ServerFailure?
    var configData = Data(#"{"referral":true,"trialCode":true,"preview":[]}"#.utf8)
    /// Fails the config read only.
    var configFailure: ServerFailure?
    var state = ServerState()
    /// The code that `make` gives.
    var ownCode = "TFAKECDE"
    var claimAnswer: ClaimAnswer?
    var rewardAnswer: RewardAnswer = .refused(.none)

    private(set) var configReads: [Bool] = []
    private(set) var meCalls: [MeRequest] = []
    private(set) var claimCalls: [ClaimRequest] = []
    private(set) var rewardCalls: [String] = []
    private(set) var forgetCalls: [String] = []
    /// Runs before an answer goes out, to change things in the middle of a call.
    var beforeAnswer: (() async -> Void)?

    func config(test: Bool) async throws -> Data {
        configReads.append(test)
        if let failure = configFailure ?? failure { throw failure }
        return configData
    }

    func me(_ request: MeRequest) async throws -> ServerState {
        meCalls.append(request)
        await beforeAnswer?()
        if let failure { throw failure }
        if request.make, state.code == nil {
            state.code = ownCode
            state.url = ReferralCode.link(for: ownCode)?.absoluteString
        }
        return state
    }

    func claim(_ request: ClaimRequest) async throws -> ClaimAnswer {
        claimCalls.append(request)
        await beforeAnswer?()
        if let failure { throw failure }
        if let claimAnswer { return claimAnswer }
        state.claim = .init(code: request.code, status: .added)
        return .good(.link(URL(string: "https://apps.apple.com/redeem?ctx=offercodes&code=FAKE")!), state)
    }

    func reward(appTx: String) async throws -> RewardAnswer {
        rewardCalls.append(appTx)
        if let failure { throw failure }
        return rewardAnswer
    }

    func forget(appTx: String) async throws {
        forgetCalls.append(appTx)
        if let failure { throw failure }
        state = ServerState()
    }
}
#endif
