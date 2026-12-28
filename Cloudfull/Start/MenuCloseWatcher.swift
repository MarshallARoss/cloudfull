//
//  MenuCloseWatcher.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI
import UIKit.UIGestureRecognizerSubclass

/// Tells when the `Menu` it sits behind closed, with or without a choice. SwiftUI has no callback for that, and
/// `onAppear` of a menu's content runs only at the first open (`onDisappear` never runs).
///
/// It uses public UIKit only. A recognizer on the window sees each touch and never takes it. After a touch on the
/// menu's button: an open menu covers the button, so a hit test at the button's centre no longer lands in the app's
/// own views. When it lands there again, the menu closed. Nothing runs without a touch on the button, so a sheet or
/// an alert from somewhere else does not count. A menu opened without a touch (VoiceOver) is not seen.
///
/// A tip that never goes would block path B for good, so two fallbacks count too: a tap on the button after which no
/// menu is seen for 3 s, and a menu that is seen but never seen to close, at the next touch in the app's own views
/// or at an app switch.
struct MenuCloseWatcher: UIViewRepresentable {
    /// The filter tip is up. Read at the touch that opens the menu.
    let tipIsUp: Bool
    /// The menu closed. The value: `tipIsUp` when it opened.
    let onClose: (Bool) -> Void

    func makeUIView(context: Context) -> WatcherView { WatcherView() }

    func updateUIView(_ view: WatcherView, context: Context) {
        view.tipIsUp = tipIsUp
        view.onClose = onClose
    }

    static func dismantleUIView(_ view: WatcherView, coordinator: ()) { view.dismantle() }

    final class WatcherView: UIView {
        var tipIsUp = false
        var onClose: (Bool) -> Void = { _ in }
        private var recognizer: TouchSpy?
        private var watching: Task<Void, Never>?
        private var menuIsUp = false
        private var openedAtTip = false
        /// The touch on the button that started the watch.
        private weak var press: UITouch?
        private var pressStart = CGPoint.zero
        private var pressIsDrag = false
        private var pressEnded: ContinuousClock.Instant?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            NotificationCenter.default.addObserver(self, selector: #selector(appResigns),
                                                   name: UIApplication.willResignActiveNotification, object: nil)
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        /// A rotation or a new layout can move the view out of its window and back: the watch goes on.
        override func didMoveToWindow() {
            super.didMoveToWindow()
            removeRecognizer()
            guard let window else { return }
            let spy = TouchSpy()
            spy.began = { [weak self] in self?.began($0) }
            spy.moved = { [weak self] in self?.moved($0) }
            spy.ended = { [weak self] in self?.ended($0) }
            window.addGestureRecognizer(spy)
            recognizer = spy
        }

        /// The button is gone, so its menu is gone too.
        func dismantle() {
            if menuIsUp { finish("menu_closed by=view_gone", later: true) }
            watching?.cancel()
            removeRecognizer()
        }

        private func removeRecognizer() {
            if let recognizer { recognizer.view?.removeGestureRecognizer(recognizer) }
            recognizer = nil
        }

        private func began(_ touch: UITouch) {
            if menuIsUp {
                // A touch in the app's own views: the menu is gone, although the hit test did not say so.
                if let root = window?.rootViewController?.view, touch.view?.isDescendant(of: root) == true {
                    finish("menu_closed by=next_touch")
                }
                return
            }
            // A sheet or the price cover is over the button, or its menu is already coming: no new watch, and a
            // running one goes on.
            if isCovered == true { return }
            watching?.cancel()
            press = nil
            guard bounds.contains(touch.location(in: self)) else { return }
            openedAtTip = tipIsUp
            press = touch
            pressStart = touch.location(in: nil)
            pressIsDrag = false
            pressEnded = nil
            log("filter_touch tip=\(openedAtTip)")
            watch()
        }

        private func moved(_ touch: UITouch) {
            guard touch === press else { return }
            let now = touch.location(in: nil)
            if hypot(now.x - pressStart.x, now.y - pressStart.y) > 10 { pressIsDrag = true }
        }

        /// Ended or cancelled: the menu can cancel the touch that opens it.
        private func ended(_ touch: UITouch) {
            guard touch === press else { return }
            moved(touch)
            if !bounds.contains(touch.location(in: self)) { pressIsDrag = true }
            pressEnded = .now
        }

        @objc private func appResigns() {
            if menuIsUp { finish("menu_closed by=app_switch") }
        }

        private func watch() {
            watching = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(100))
                    guard !Task.isCancelled, let self else { return }
                    self.look()
                }
            }
        }

        private func look() {
            if let covered = isCovered {
                if covered {
                    if !menuIsUp { log("menu_covered") }
                    menuIsUp = true
                    return
                }
                if menuIsUp { return finish("menu_closed by=hit_test") }
            }
            guard !menuIsUp, let pressEnded else { return }
            if pressIsDrag {
                watching?.cancel()   // a drag opened nothing
            } else if ContinuousClock.now - pressEnded > .seconds(3) {
                finish("fallback")   // a tap, and no menu was seen
            }
        }

        private func finish(_ line: String, later: Bool = false) {
            log(line)
            watching?.cancel()
            menuIsUp = false
            press = nil
            let report = onClose, value = openedAtTip
            if later {
                Task { @MainActor in report(value) }   // not during a view update
            } else {
                report(value)
            }
        }

        private func log(_ line: String) {
            #if DEBUG
            DiagnosticsLog.shared.log("StartTips", line)
            #endif
        }

        private var isCovered: Bool? {
            guard let window, let root = window.rootViewController?.view else { return nil }
            let centre = convert(CGPoint(x: bounds.midX, y: bounds.midY), to: nil)
            return window.hitTest(centre, with: nil)?.isDescendant(of: root) != true
        }
    }

    /// Sees each touch in the window and never recognises anything, so it changes nothing for anyone else.
    private final class TouchSpy: UIGestureRecognizer {
        var began: (UITouch) -> Void = { _ in }
        var moved: (UITouch) -> Void = { _ in }
        var ended: (UITouch) -> Void = { _ in }

        init() {
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
        }

        override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { touches.forEach(began) }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { touches.forEach(moved) }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            touches.forEach(ended)
            state = .failed
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            touches.forEach(ended)
            state = .failed
        }
    }
}
