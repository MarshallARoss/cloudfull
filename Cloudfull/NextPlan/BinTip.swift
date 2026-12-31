//
//  BinTip.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// The rule of the bin tip: "You have 12 GB in your bin. Tap to empty it." It shows under the bin button.
enum BinTipRule {
    /// The bin holds at least this much: 10 GB, decimal. One constant, so the owner can change it.
    static let limitBytes: Int64 = 10_000_000_000

    /// The tip goes away after this many seconds.
    /// A DEBUG run with `-cloudfull-bin-tip-long` keeps it 60 s, for UI tests on slow simulators. Release code: 8 s.
    static var seconds: Double {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-cloudfull-bin-tip-long") { return 60 }
        #endif
        return 8
    }

    /// The bytes the tip, the card and the "ready to go" bubble read. A DEBUG run with `-cloudfull-bin-bytes=<GB>` fakes them.
    static func effectiveBytes(real: Int64) -> Int64 {
        #if DEBUG
        for argument in ProcessInfo.processInfo.arguments where argument.hasPrefix("-cloudfull-bin-bytes=") {
            if let gigabytes = Double(argument.dropFirst("-cloudfull-bin-bytes=".count)) { return Int64(gigabytes * 1e9) }
        }
        #endif
        return real
    }

    /// True when the bin holds enough (`>=`), and the tip did not show today.
    static func shouldShow(pendingBytes: Int64, lastShownDay: String?, today: String, limit: Int64 = limitBytes) -> Bool {
        pendingBytes >= limit && lastShownDay != today
    }
}

/// Holds whether the bin tip is up. At most once per calendar day, never over another message.
@MainActor
final class BinTipStore: ObservableObject {
    static let shared = BinTipStore()
    static let lastDayKey = "binTip.lastDay"

    @Published private(set) var isUp = false
    /// The bytes the text names, fixed when the tip came up.
    @Published private(set) var bytes: Int64 = 0

    private let defaults: UserDefaults
    private let now: () -> Date
    private let calendar: () -> Calendar
    private var hideTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = { Date() },
         calendar: @escaping () -> Calendar = { StreakStore.liveCalendar() }) {
        self.defaults = defaults
        self.now = now
        self.calendar = calendar
        #if DEBUG
        // A test run that fakes the bin size starts with a new day for the tip.
        if ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("-cloudfull-bin-bytes=") }) {
            defaults.removeObject(forKey: Self.lastDayKey)
        }
        #endif
    }

    private var today: String { StreakDay.key(for: now(), calendar: calendar()) }

    /// How many bin buttons that can show the tip are on screen now. A pose with no bubble (no room) has none, and
    /// then `consider` runs nothing, counts nothing and says nothing.
    private(set) var hostCount = 0
    func hostAppeared() { hostCount += 1 }
    func hostDisappeared() { hostCount = max(hostCount - 1, 0) }

    /// Called often (the bin changed, or a second passed). `blocked` is true when a start tip, a streak message, a
    /// sheet or a price screen is up. The cheap checks come first: the gate and `blocked` are only read when the bin
    /// holds enough and the tip did not show today.
    func consider(pendingBytes: Int64, gate: @autoclosure () -> MessageGate, blocked: @autoclosure () -> Bool,
                  appIsActive: (@MainActor () -> Bool)? = nil) {
        guard !isUp, hostCount > 0 else { return }
        guard BinTipRule.shouldShow(pendingBytes: pendingBytes, lastShownDay: defaults.string(forKey: Self.lastDayKey), today: today) else { return }
        guard appIsActive?() ?? ForegroundRule.mayRunNow, !blocked(), gate().isClear else { return }
        defaults.set(today, forKey: Self.lastDayKey)
        bytes = pendingBytes
        isUp = true
        Usage.shared.binTipShown()
        let text = Self.text(bytes: pendingBytes)
        AccessibilityNotification.Announcement(text).post()
        hideTask?.cancel()
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(BinTipRule.seconds))
            if !Task.isCancelled { self?.isUp = false }
        }
    }

    /// A tap on the bubble. The caller opens the bin.
    func tapped() {
        Usage.shared.binTipTapped()
        hide()
    }

    /// The bin opened: the tip goes.
    func binOpened() { hide() }

    func hide() {
        hideTask?.cancel()
        hideTask = nil
        if isUp { isUp = false }
    }

    static func text(bytes: Int64) -> String {
        let size = Fmt.bytes(bytes)
        let first = String(localized: "You have \(size) in your bin", comment: "Tip under the bin button, line 1. The size is for example '12 GB'.")
        let second = String(localized: "Tap to empty it", comment: "Tip under the bin button, line 2.")
        return first + "\n" + second
    }
}

/// The white bubble of a bin tip, with a small arrow. Two lines, black text, as the start tips.
struct BinTipBubble: View {
    enum Arrow { case up, down }

    let text: String
    var arrow: Arrow = .up
    var trailingEdge = true
    /// The arrow points from the middle of the bubble (the chin bubble above Empty Bin).
    var arrowAtCenter = false
    var identifier = "bin_tip"
    /// The bubble under the bin button opens the bin. The "ready to go" bubble above Empty Bin is only a hint: with
    /// VoiceOver it is no button.
    var isButton = true

    var body: some View {
        VStack(alignment: arrowAtCenter ? .center : (trailingEdge ? .trailing : .leading), spacing: -1) {
            if arrow == .up { triangle.padding(.horizontal, arrowAtCenter ? 0 : 22) }
            Text(text)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.black)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: true, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
            if arrow == .down { triangle.rotationEffect(.degrees(180)).padding(.horizontal, arrowAtCenter ? 0 : 22) }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text.replacingOccurrences(of: "\n", with: ". "))
        .accessibilityAddTraits(isButton ? .isButton : [])
        .accessibilityIdentifier(identifier)
    }

    private var triangle: some View {
        BinTipTriangle().fill(.white).frame(width: 16, height: 9)
    }
}

private struct BinTipTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.midX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            p.closeSubpath()
        }
    }
}

extension View {
    /// The bin tip under a bin button. A tap on it opens the bin (`open`). The bubble and the button share one side
    /// edge, so the bubble stays on screen.
    func binTip(atTrailing: Bool, open: @escaping () -> Void) -> some View {
        modifier(BinTipModifier(atTrailing: atTrailing, open: open))
    }
}

private struct BinTipModifier: ViewModifier {
    let atTrailing: Bool
    let open: () -> Void
    @ObservedObject private var tip = BinTipStore.shared

    func body(content: Content) -> some View {
        content
            // This bin button can show the tip. A pose without it never starts the tip.
            .onAppear { BinTipStore.shared.hostAppeared() }
            .onDisappear { BinTipStore.shared.hostDisappeared() }
            .overlay(alignment: atTrailing ? .bottomTrailing : .bottomLeading) {
            Color.clear
                .frame(width: 0, height: 0)
                .overlay(alignment: atTrailing ? .topTrailing : .topLeading) {
                    if tip.isUp {
                        Button {
                            BinTipStore.shared.tapped()
                            open()
                        } label: {
                            BinTipBubble(text: BinTipStore.text(bytes: tip.bytes), trailingEdge: atTrailing)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 10)
                        .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.25), value: tip.isUp)
        }
    }
}
