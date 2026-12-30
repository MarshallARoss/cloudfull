//
//  ReferralServerTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// Stands in for the network under `LiveServerClient`.
final class ReferralStubProtocol: URLProtocol {
    struct Stub {
        var status = 200
        var body = "{}"
        var error: URLError.Code?
    }
    nonisolated(unsafe) static var stub = Stub()
    nonisolated(unsafe) static var requests: [(url: String, method: String, body: String, type: String?)] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                body.append(contentsOf: buffer[0..<n])
            }
            stream.close()
        }
        Self.requests.append((request.url?.absoluteString ?? "", request.httpMethod ?? "",
                              String(decoding: body, as: UTF8.self), request.value(forHTTPHeaderField: "Content-Type")))
        if let code = Self.stub.error {
            client?.urlProtocol(self, didFailWithError: URLError(code))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.stub.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.stub.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite("ReferralServerTests", .serialized)
@MainActor
struct ReferralServerTests {
    private func client(online: Bool = true) -> LiveServerClient {
        let configuration = LiveServerClient.configuration()
        configuration.protocolClasses = [ReferralStubProtocol.self]
        ReferralStubProtocol.requests = []
        ReferralStubProtocol.stub = .init()
        return LiveServerClient(session: URLSession(configuration: configuration), isOnline: { online })
    }

    /// The `State` as `functions/src/rewards.ts` sends it.
    private let stateJSON = """
    {"code":"K7MWP4XR","url":"https://get.cloudfull.app/f/K7MWP4XR","joined":5,"paid":3,"monthsEarned":3,
     "monthsUsed":1,"reward":{"status":"ready","months":2,"friends":2,"waiting":2},
     "claim":{"code":"PQ4R7TWX","status":"joined","accepted":true},"push":true,"later":{"a":1}}
    """

    @Test("The server's state is read, unknown fields are ignored and missing ones are empty")
    func state() throws {
        let state = try JSONDecoder().decode(ServerState.self, from: Data(stateJSON.utf8))
        #expect(state.code == "K7MWP4XR" && state.joined == 5 && state.paid == 3 && state.push)
        #expect(state.monthsEarned == 3 && state.monthsUsed == 1)
        #expect(state.reward.status == .ready && state.reward.months == 2 && state.reward.waiting == 2)
        #expect(state.claim == .init(code: "PQ4R7TWX", status: .joined, accepted: true))
        // What is saved reads back the same.
        #expect(try JSONDecoder().decode(ServerState.self, from: JSONEncoder().encode(state)) == state)
        let empty = try JSONDecoder().decode(ServerState.self, from: Data(#"{"code":null,"claim":null}"#.utf8))
        #expect(empty == ServerState())
        let new = try JSONDecoder().decode(ServerState.self, from: Data(#"{"reward":{"status":"someday","months":1}}"#.utf8))
        #expect(new.reward.status == .none && new.reward.waiting == 1)
    }

    @Test("The claim answers")
    func claimAnswers() throws {
        func answer(_ json: String) throws -> ClaimAnswer {
            try JSONDecoder().decode(ClaimAnswer.self, from: Data(json.utf8))
        }
        let url = "https://apps.apple.com/redeem?ctx=offercodes&id=6816547769&code=ABC"
        #expect(try answer(#"{"result":"good","redeem":{"method":"link","url":"\#(url)"},"state":{}}"#)
                == .good(.link(URL(string: url)!), ServerState()))
        #expect(try answer(#"{"result":"good","redeem":{"method":"sheet","code":"ONE"},"state":{}}"#)
                == .good(.sheet(code: "ONE"), ServerState()))
        #expect(try answer(#"{"result":"badCode"}"#) == .badCode)
        #expect(try answer(#"{"result":"ownCode"}"#) == .ownCode)
        #expect(try answer(#"{"result":"hadPlan"}"#) == .hadPlan)
        for bad in [#"{"result":"new"}"#,
                    #"{"result":"good","redeem":{"method":"link","url":"https://evil.example/redeem"},"state":{}}"#,
                    #"{"result":"good","redeem":{"method":"link","url":"http://apps.apple.com/redeem"},"state":{}}"#,
                    #"{"result":"good","redeem":{"method":"other"},"state":{}}"#] {
            #expect(throws: (any Error).self) { try answer(bad) }
        }
    }

    @Test("The reward answers")
    func rewardAnswers() throws {
        func answer(_ json: String) throws -> RewardAnswer {
            try JSONDecoder().decode(RewardAnswer.self, from: Data(json.utf8))
        }
        #expect(try answer(#"{"months":3,"productId":"p","offerId":"give_3_100b","jws":"a.b.c"}"#)
                == .offer(.init(months: 3, productId: "p", offerId: "give_3_100b", jws: "a.b.c")))
        for word in ["none", "waitsFree", "waitsFirstPayment"] {
            #expect(try answer(#"{"error":"\#(word)"}"#) == .refused(RewardRefusal(rawValue: word)!))
        }
    }

    @Test("Each call: its path, POST and JSON; a nil field is left out")
    func calls() async throws {
        let client = client()
        ReferralStubProtocol.stub.body = #"{"state":{}}"#
        _ = try await client.me(MeRequest(appTx: "tx", kind: nil, make: true))
        ReferralStubProtocol.stub.body = #"{"result":"badCode"}"#
        _ = try await client.claim(ClaimRequest(appTx: "tx", code: "K7MWP4XR", source: .paste, savedAt: 5))
        ReferralStubProtocol.stub.body = #"{"error":"none"}"#
        _ = try await client.reward(appTx: "tx")
        ReferralStubProtocol.stub.body = #"{"ok":true}"#
        try await client.forget(appTx: "tx")
        ReferralStubProtocol.stub.body = #"{"referral":false}"#
        _ = try await client.config(test: false)
        _ = try await client.config(test: true)

        let requests = ReferralStubProtocol.requests
        #expect(requests.map(\.url) == ["v1/me", "v1/claim", "v1/reward", "v1/forget", "config/v1.json",
                                        "config/v1-test.json"].map { "https://get.cloudfull.app/\($0)" })
        #expect(requests.map(\.method) == ["POST", "POST", "POST", "POST", "GET", "GET"])
        #expect(requests[0].type == "application/json")
        let me = try #require(try JSONSerialization.jsonObject(with: Data(requests[0].body.utf8)) as? [String: Any])
        #expect(Set(me.keys) == ["appTx", "make", "askApple"])
        let claim = try #require(try JSONSerialization.jsonObject(with: Data(requests[1].body.utf8)) as? [String: Any])
        #expect(Set(claim.keys) == ["appTx", "code", "source", "savedAt"])
        #expect(claim["source"] as? String == "paste")
        #expect(requests[4].body.isEmpty, "no id goes with the switch read")
    }

    @Test("Offline only with no connection; everything else is busy")
    func failures() async {
        for (stub, online, expected) in [
            (ReferralStubProtocol.Stub(status: 500, body: #"{"error":"server"}"#), true, ServerFailure.busy),
            (.init(status: 429), true, .busy),
            (.init(status: 401), true, .busy),
            (.init(body: "not json"), true, .busy),
            (.init(error: .timedOut), true, .busy),
            (.init(error: .cannotConnectToHost), true, .busy),
            (.init(error: .notConnectedToInternet), true, .offline),
            (.init(error: .dataNotAllowed), true, .offline),
            (.init(error: .timedOut), false, .offline),
        ] {
            let client = client(online: online)
            ReferralStubProtocol.stub = stub
            await #expect(throws: expected) { _ = try await client.me(MeRequest(appTx: "tx")) }
        }
    }

    @Test("No cookies, no cache, 10 seconds")
    func session() {
        let c = LiveServerClient.configuration()
        #expect(c.httpCookieStorage == nil && !c.httpShouldSetCookies && c.urlCache == nil)
        #expect(c.timeoutIntervalForRequest == 10 && !c.waitsForConnectivity)
    }

    @Test("The switch file: off by default, unknown fields kept, preview by hash")
    func config() async {
        #expect(ServerConfig.parse(Data("[]".utf8)) == nil)
        #expect(ServerConfig.parse(Data(#"{"trialCode":true}"#.utf8)) == nil)
        let parsed = ServerConfig.parse(Data(#"{"referral":true,"later":5}"#.utf8))
        #expect(parsed == ServerConfig(referral: true))
        let hash = ServerConfig.hash("K7MWP4XR")
        #expect(hash.count == 64)
        #expect(ServerConfig(preview: [hash.uppercased()]).isPreview("K7MWP4XR"))
        #expect(!ServerConfig(preview: [hash]).isPreview("K7MWP4XS"))

        let defaults = ReferralHarness.throwaway("config")
        let server = FakeServerClient()
        server.configData = Data(#"{"referral":true,"later":{"b":2}}"#.utf8)
        var test = true
        let store = ServerConfigStore(client: server, defaults: defaults, now: { Date() }, isTest: { test })
        #expect(store.current == .off)
        await store.refresh()
        #expect(store.current.referral)
        #expect(String(decoding: defaults.data(forKey: ServerConfigStore.dataKey)!, as: UTF8.self).contains("later"))
        // TestFlight, then the App Store copy: the sandbox file does not count, also when the read fails.
        test = false
        server.configFailure = .busy
        await store.refresh()
        #expect(store.current == .off)
        #expect(server.configReads == [true, false])
    }
}
