//
//  NextPlanDebugHost.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

#if DEBUG
import Combine
import SwiftUI

/// DEBUG only: `-cloudfull-nextplan=<libraryGB>,<clearedTotalGB>,<clearedNowGB>` shows the screen after Empty Bin for
/// that case, over the app, once the app is clear. The screens use no real bin. Each number is the GB the screen shows:
/// the library in iCloud GB (binary), the cleared sizes in decimal GB.
struct NextPlanDebugHost: View {
    @State private var content: ClearedContent?
    @State private var done = false
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            if let content {
                YouClearedView(content: content) { self.content = nil }
                    .transition(.opacity)
            }
        }
        .onReceive(ticker) { _ in
            guard !done, let args = StreakLaunch.nextPlan, MessageGate.live().isClear else { return }
            done = true
            let screen = NextPlanMath.screen(librarySize: Int64(args.library * NextPlanMath.gb), clearedTotal: Int64(args.total * 1e9),
                                             clearedNow: Int64(args.now * 1e9))
            content = ClearedContent(bytes: Int64(args.now * 1e9), isEstimated: false, total: Int64(args.total * 1e9),
                                     screen: screen, showsShare: true)
        }
    }
}
#else
import SwiftUI
struct NextPlanDebugHost: View { var body: some View { EmptyView() } }
#endif
