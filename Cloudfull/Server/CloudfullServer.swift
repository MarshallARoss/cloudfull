//
//  CloudfullServer.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// The only file of the app that talks to our own host. It holds the wire types of the `/v1/` calls and the
/// one live client. No cookies, no cache, a 10 second limit, and no account: the only proof that a call sends
/// is Apple's signed `AppTransaction`. Photos never go to the server.

/// The two ways a call fails: the phone has no connection, or anything else.
enum ServerFailure: Error, Equatable {
    case offline
    case busy

    /// `offline` only when the phone has no connection, so nobody with good Wi-Fi reads "No internet".
    static func of(_ error: Error, pathSatisfied: Bool) -> ServerFailure {
        if let failure = error as? ServerFailure { return failure }
        if !pathSatisfied { return .offline }
        switch (error as? URLError)?.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff: return .offline
        default: return .busy
        }
    }
}

// MARK: - Wire types

/// `/v1/me`. A nil field is left out of the JSON.
struct MeRequest: Encodable, Equatable {
    struct Seen: Encodable, Equatable {
        var joined: Int
        var paid: Int
    }
    struct Push: Encodable, Equatable {
        var on: Bool
        var token: String?
        /// `production` or `development`.
        var apns: String?
    }
    var appTx: String
    /// `monthly`, `trial`, `lifetime`, `early`, `family` or `none`. Nil while the app does not know yet.
    var kind: String?
    /// True only at the tap on "Share my link": the server makes the code if there is none.
    var make = false
    /// True after a code redeem or a confirm: the server reads Apple now.
    var askApple = false
    var seen: Seen?
    var push: Push?
}

/// How a code came in (`/v1/claim`).
enum ClaimSource: String, Encodable, Equatable {
    case link, paste, typed
}

struct ClaimRequest: Encodable, Equatable {
    var appTx: String
    var code: String
    var source: ClaimSource
    /// Seconds since 1970: when the phone got the code.
    var savedAt: Int
}

/// The status of a friend's claim. The raw values are the wire words.
enum ReferralClaimStatus: String, Equatable, Comparable {
    case added, joined, paid, refunded

    private var rank: Int {
        switch self {
        case .added: return 0
        case .joined: return 1
        case .paid: return 2
        case .refunded: return 3
        }
    }
    static func < (a: ReferralClaimStatus, b: ReferralClaimStatus) -> Bool { a.rank < b.rank }
}

enum ReferralRewardStatus: String, Equatable {
    case none, ready, waitsFree, waitsFirstPayment
}

/// The server's `State`. Unknown fields are ignored and missing fields take the empty value, so an older app
/// keeps working when the server adds something.
struct ServerState: Codable, Equatable {
    struct Reward: Codable, Equatable {
        /// The raw word. `status` is the known value.
        var statusWord = "none"
        /// The length of the next confirm.
        var months = 0
        /// Friends who paid since the last `seen.paid`.
        var friends = 0
        /// All months that wait.
        var waiting = 0

        var status: ReferralRewardStatus { ReferralRewardStatus(rawValue: statusWord) ?? .none }

        enum CodingKeys: String, CodingKey {
            case statusWord = "status"
            case months, friends, waiting
        }
        init(status: ReferralRewardStatus = .none, months: Int = 0, friends: Int = 0, waiting: Int? = nil) {
            statusWord = status.rawValue
            self.months = months
            self.friends = friends
            self.waiting = waiting ?? months
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            statusWord = try c.decodeIfPresent(String.self, forKey: .statusWord) ?? "none"
            months = try c.decodeIfPresent(Int.self, forKey: .months) ?? 0
            friends = try c.decodeIfPresent(Int.self, forKey: .friends) ?? 0
            waiting = try c.decodeIfPresent(Int.self, forKey: .waiting) ?? months
        }
    }
    struct Claim: Codable, Equatable {
        var code: String
        var statusWord: String
        /// Apple has the friend's offer on this plan.
        var accepted: Bool

        var status: ReferralClaimStatus { ReferralClaimStatus(rawValue: statusWord) ?? .added }

        enum CodingKeys: String, CodingKey {
            case code, accepted
            case statusWord = "status"
        }
        init(code: String, status: ReferralClaimStatus, accepted: Bool = false) {
            self.code = code
            statusWord = status.rawValue
            self.accepted = accepted
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            code = try c.decode(String.self, forKey: .code)
            statusWord = try c.decodeIfPresent(String.self, forKey: .statusWord) ?? "added"
            accepted = try c.decodeIfPresent(Bool.self, forKey: .accepted) ?? false
        }
    }

    var code: String?
    var url: String?
    var joined = 0
    var paid = 0
    var monthsEarned = 0
    var monthsUsed = 0
    var reward = Reward()
    var claim: Claim?
    var push = false

    enum CodingKeys: String, CodingKey {
        case code, url, joined, paid, monthsEarned, monthsUsed, reward, claim, push
    }
    init(code: String? = nil, url: String? = nil, joined: Int = 0, paid: Int = 0, monthsEarned: Int = 0,
         monthsUsed: Int = 0, reward: Reward = Reward(), claim: Claim? = nil, push: Bool = false) {
        self.code = code
        self.url = url
        self.joined = joined
        self.paid = paid
        self.monthsEarned = monthsEarned
        self.monthsUsed = monthsUsed
        self.reward = reward
        self.claim = claim
        self.push = push
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decodeIfPresent(String.self, forKey: .code)
        url = try c.decodeIfPresent(String.self, forKey: .url)
        joined = try c.decodeIfPresent(Int.self, forKey: .joined) ?? 0
        paid = try c.decodeIfPresent(Int.self, forKey: .paid) ?? 0
        monthsEarned = try c.decodeIfPresent(Int.self, forKey: .monthsEarned) ?? 0
        monthsUsed = try c.decodeIfPresent(Int.self, forKey: .monthsUsed) ?? 0
        reward = try c.decodeIfPresent(Reward.self, forKey: .reward) ?? Reward()
        claim = try c.decodeIfPresent(Claim.self, forKey: .claim)
        push = try c.decodeIfPresent(Bool.self, forKey: .push) ?? false
    }
}

/// How the friend gets to Apple with the free month.
enum RedeemAction: Equatable {
    /// Live: Apple's page in the App Store.
    case link(URL)
    /// Sandbox and TestFlight: a one-time code for Apple's sheet in the app.
    case sheet(code: String)
}

enum ClaimAnswer: Equatable {
    case good(RedeemAction, ServerState)
    case badCode, ownCode, hadPlan
}

extension ClaimAnswer: Decodable {
    private enum CodingKeys: String, CodingKey { case result, redeem, state }
    private struct Redeem: Decodable {
        var method: String
        var url: String?
        var code: String?
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .result) {
        case "badCode": self = .badCode
        case "ownCode": self = .ownCode
        case "hadPlan": self = .hadPlan
        case "good":
            let redeem = try c.decode(Redeem.self, forKey: .redeem)
            let state = try c.decode(ServerState.self, forKey: .state)
            // The app opens this address, so only an Apple https page passes.
            if redeem.method == "link", let text = redeem.url, let url = URL(string: text),
               url.scheme == "https", url.host() == "apps.apple.com" {
                self = .good(.link(url), state)
            } else if redeem.method == "sheet", let code = redeem.code, !code.isEmpty {
                self = .good(.sheet(code: code), state)
            } else {
                throw DecodingError.dataCorruptedError(forKey: .redeem, in: c, debugDescription: "unknown redeem")
            }
        default:
            throw DecodingError.dataCorruptedError(forKey: .result, in: c, debugDescription: "unknown result")
        }
    }
}

enum RewardRefusal: String, Equatable {
    case none, waitsFree, waitsFirstPayment
}

enum RewardAnswer: Equatable {
    case offer(RewardOffer)
    case refused(RewardRefusal)
}

extension RewardAnswer: Decodable {
    private enum CodingKeys: String, CodingKey { case error }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let word = try c.decodeIfPresent(String.self, forKey: .error) {
            self = .refused(RewardRefusal(rawValue: word) ?? .none)
        } else {
            self = .offer(try RewardOffer(from: decoder))
        }
    }
}

// MARK: - The client

/// What the referral code needs from our host. Every call throws a `ServerFailure`.
@MainActor
protocol ServerClient: AnyObject {
    /// The on and off switches. No id goes with it. `test` picks the sandbox file.
    func config(test: Bool) async throws -> Data
    func me(_ request: MeRequest) async throws -> ServerState
    func claim(_ request: ClaimRequest) async throws -> ClaimAnswer
    func reward(appTx: String) async throws -> RewardAnswer
    func forget(appTx: String) async throws
}

@MainActor
final class LiveServerClient: ServerClient {
    nonisolated static let liveBase = URL(string: "https://\(ReferralCode.host)")!
    nonisolated static let timeout: TimeInterval = 10

    private let base: URL
    private let session: URLSession
    private let isOnline: () -> Bool

    init(base: URL = LiveServerClient.liveBase, session: URLSession? = nil,
         isOnline: @escaping () -> Bool = { NetworkPath.shared.isSatisfied }) {
        self.base = base
        self.session = session ?? URLSession(configuration: Self.configuration())
        self.isOnline = isOnline
    }

    static func configuration() -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = timeout
        c.timeoutIntervalForResource = timeout
        c.waitsForConnectivity = false
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.urlCredentialStorage = nil
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return c
    }

    func config(test: Bool) async throws -> Data {
        try await send(URLRequest(url: base.appending(path: "config/\(test ? "v1-test" : "v1").json")))
    }

    func me(_ request: MeRequest) async throws -> ServerState {
        struct Answer: Decodable { var state: ServerState }
        let answer: Answer = try await post("v1/me", request)
        return answer.state
    }

    func claim(_ request: ClaimRequest) async throws -> ClaimAnswer {
        try await post("v1/claim", request)
    }

    func reward(appTx: String) async throws -> RewardAnswer {
        try await post("v1/reward", ["appTx": appTx])
    }

    func forget(appTx: String) async throws {
        struct Answer: Decodable { var ok: Bool }
        let answer: Answer = try await post("v1/forget", ["appTx": appTx])
        guard answer.ok else { throw ServerFailure.busy }
    }

    private func post<Body: Encodable, Answer: Decodable>(_ path: String, _ body: Body) async throws -> Answer {
        var request = URLRequest(url: base.appending(path: path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        let data = try await send(request)
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw ServerFailure.busy }
        return answer
    }

    private func send(_ request: URLRequest) async throws -> Data {
        do {
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ServerFailure.busy }
            return data
        } catch {
            throw ServerFailure.of(error, pathSatisfied: isOnline())
        }
    }
}

/// A client that never leaves the phone: every call fails. For test runs and forks.
@MainActor
final class NoServerClient: ServerClient {
    func config(test: Bool) async throws -> Data { throw ServerFailure.busy }
    func me(_ request: MeRequest) async throws -> ServerState { throw ServerFailure.busy }
    func claim(_ request: ClaimRequest) async throws -> ClaimAnswer { throw ServerFailure.busy }
    func reward(appTx: String) async throws -> RewardAnswer { throw ServerFailure.busy }
    func forget(appTx: String) async throws { throw ServerFailure.busy }
}
