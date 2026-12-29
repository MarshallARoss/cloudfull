//
//  ClipApp.swift
//  CloudfullClip
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// The App Clip of a friend link. It keeps the code for the app, then offers the app.
/// It has no ad SDK, no usage record, no purchase and no notification.
@main
struct ClipApp: App {
    @StateObject private var model = ClipModel()

    var body: some Scene {
        WindowGroup {
            ClipView(model: model)
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let url = activity.webpageURL { model.open(url) }
                }
                #if DEBUG
                .task {
                    // `-cloudfull-clip-url=<link>`: a simulator launch cannot send a link to a clip.
                    if let url = ClipDebug.value("-cloudfull-clip-url=").flatMap(URL.init(string:)) { model.open(url) }
                }
                #endif
        }
    }
}

@MainActor
final class ClipModel: ObservableObject {
    @Published var showsStore = false
    private var code: String?
    private let server = ClipServer()

    /// A link without a code shows the same screen and keeps nothing.
    func open(_ url: URL) {
        guard let found = ReferralCode.parse(url.absoluteString) else { return }
        code = found
        ReferralInbox.shared.save(code: found)
        server.count(.card, code: found)
    }

    func getApp() {
        if let code { server.count(.getApp, code: code) }
        showsStore = true
    }
}

/// The two counts of the clip, `POST /v1/event`. No answer is read: the screen never waits.
struct ClipServer {
    enum Event: String {
        /// The clip opened with a code.
        case card
        /// The button "Get the app".
        case getApp
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 10
        return URLSession(configuration: configuration)
    }()

    private var base: String {
        #if DEBUG
        if let other = ClipDebug.value("-cloudfull-server=") { return other }
        #endif
        return "https://\(ReferralCode.host)"
    }

    func count(_ event: Event, code: String) {
        guard let url = URL(string: base + "/v1/event") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["code": code, "type": event.rawValue])
        Self.session.dataTask(with: request).resume()
    }
}

#if DEBUG
enum ClipDebug {
    static func value(_ prefix: String) -> String? {
        ProcessInfo.processInfo.arguments.first { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
    }
}
#endif
