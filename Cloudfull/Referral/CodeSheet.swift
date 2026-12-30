//
//  CodeSheet.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI
import UIKit

/// What opens the code box. Use it with `.sheet(item:)`.
struct CodeBoxRequest: Identifiable, Equatable {
    /// Filled in when a link brought the code.
    var code = ""
    /// The words of screen 26 show at once.
    var hadPlan = false
    /// How the filled-in code came in: by a link, else what it was before the box closed.
    var filledBy: ClaimSource = .link

    var id: String { "\(hadPlan ? "had" : "new")-\(code)" }
}

/// The code box (screens 21, 24 to 27, N8, N9): a text field, Apple's Paste button and "Add". A small white sheet.
/// It closes only after a good answer. After an error the text stays.
///
/// The counts "Enter code" and "Got a link or code?" are the caller's: `ReferralStore.codeBoxOpened(from:)`.
struct CodeSheet: View {
    @ObservedObject var store: ReferralStore
    /// The price screen's source, for the mark of Apple's page. Nil in Settings.
    var paywallSource: Entitlements.PaywallSource?
    /// The DEBUG screens: the buttons do nothing, so no server and no count.
    var isPreview = false
    /// A seam for the tests: the box sends its filled-in code as soon as it is up.
    var sendsAtOnce = false
    /// A seam for the tests: after the free week's good answer, "Add" is tapped one more time.
    var tapsAddAgain = false
    /// How long the line N9 stays. A test makes it long, to prove what a tap does.
    var closeDelay = CodeSheet.closeDelay
    private let request: CodeBoxRequest
    @ObservedObject private var entitlements: Entitlements

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var text: String
    /// The text that the Paste button put in. Unchanged at "Add", the source is "paste".
    @State private var pasted: String?
    @State private var error: String?
    @State private var busy = false
    /// The free week's good answer (N9) is up: the box closes by itself, or at a tap on "Add".
    @State private var finished = false
    @State private var closing: Task<Void, Never>?
    @FocusState private var fieldFocused: Bool
    @State private var contentHeight: CGFloat = 250
    @ScaledMetric(relativeTo: .title) private var titleSize: CGFloat = 26
    @ScaledMetric(relativeTo: .body) private var fieldSize: CGFloat = 18
    @ScaledMetric(relativeTo: .subheadline) private var errorSize: CGFloat = 15.5
    @ScaledMetric(relativeTo: .body) private var fieldHeight: CGFloat = 60

    static let sideInset: CGFloat = 24
    /// How long the line N9 stays before the box closes.
    nonisolated static let closeDelay: Duration = .seconds(2)

    /// `error` is a seam for the pictures.
    @MainActor
    init(store: ReferralStore? = nil, request: CodeBoxRequest = CodeBoxRequest(),
         paywallSource: Entitlements.PaywallSource? = nil, error: String? = nil, isPreview: Bool = false,
         entitlements: Entitlements? = nil, sendsAtOnce: Bool = false, tapsAddAgain: Bool = false,
         closeDelay: Duration = CodeSheet.closeDelay) {
        self.sendsAtOnce = sendsAtOnce
        self.tapsAddAgain = tapsAddAgain
        self.closeDelay = closeDelay
        self.isPreview = isPreview
        self.request = request
        _entitlements = ObservedObject(wrappedValue: entitlements ?? .shared)
        self.store = store ?? .shared
        self.paywallSource = paywallSource
        _text = State(initialValue: request.code)
        _error = State(initialValue: error ?? (request.hadPlan ? ReferralCopy.CodeBox.newPeopleOnly : nil))
    }

    /// At the accessibility sizes the content can be taller than a small sheet: then the sheet is large and scrolls.
    private var fitsSmallDetent: Bool { !typeSize.isAccessibilitySize }

    var body: some View {
        ScrollView {
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color.white)
        .preferredColorScheme(.light)
        .presentationDetents(fitsSmallDetent ? [.height(contentHeight)] : [.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color.white)
        .presentationCornerRadius(38)
        // With the switch off the box goes.
        .onChange(of: store.isOn) { old, on in
            if old, !on, !isPreview { dismiss() }
        }
        // The price is due and this box is not the price screen's own: it gives way, or the price cannot come up.
        .onChange(of: entitlements.paywallRequest != nil, initial: true) { _, due in
            if due, paywallSource == nil, !isPreview { giveWayToPrice() }
        }
        .onAppear { if sendsAtOnce { add() } }
        .onDisappear { closing?.cancel() }
    }

    private func giveWayToPrice() {
        store.keepCodeBox(text: text, source: Self.source(of: text, request: request, pasted: pasted))
        dismiss()
    }

    /// How the text in the box came in: unchanged from the link, by the Paste button, or typed.
    static func source(of text: String, request: CodeBoxRequest, pasted: String?) -> ClaimSource {
        if !request.code.isEmpty, text == request.code { return request.filledBy }
        return text == pasted ? .paste : .typed
    }

    private var content: some View {
        VStack(spacing: 0) {
            BalancedText(text: ReferralCopy.CodeBox.title)
                .font(.system(size: titleSize, weight: .heavy))
                .tracking(-0.4)
                .foregroundStyle(OnboardingStyle.navy)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("referral_code_title")
                .padding(.top, 39)

            field
                .padding(.top, 18)

            // The line keeps its place with no error, so "Add" never moves.
            ZStack {
                Text(verbatim: " ").accessibilityHidden(true)
                if let error {
                    BalancedText(text: error)
                        .accessibilityIdentifier("referral_code_error")
                }
            }
            .font(.system(size: errorSize, weight: .semibold))
            .foregroundStyle(OnboardingStyle.navy)
            .frame(minHeight: 22)
            .padding(.top, 10)

            Button(action: add) {
                ZStack {
                    Text(ReferralCopy.CodeBox.add).opacity(busy ? 0 : 1)
                    if busy { ProgressView().tint(.white) }
                }
            }
            // Always navy, as in the picture. With an empty field a tap puts the cursor in it.
            .buttonStyle(SkyPrimaryButtonStyle())
            .allowsHitTesting(!busy)
            .accessibilityLabel(ReferralCopy.CodeBox.add)
            .accessibilityIdentifier("referral_code_add")
            .padding(.top, 14)
        }
        .padding(.horizontal, Self.sideInset)
        .padding(.bottom, 12)
        .frame(maxWidth: OnboardingStyle.maxColumnWidth)
        .frame(maxWidth: .infinity)
    }

    private var field: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            TextField(text: $text, prompt: Text(ReferralCopy.CodeBox.placeholder)
                .fontWeight(.regular)
                .foregroundStyle(Color.black.opacity(0.5))) {
                    Text(ReferralCopy.CodeBox.placeholder)
                }
                .font(.system(size: fieldSize, weight: .semibold))
                .foregroundStyle(OnboardingStyle.navy)
                .tint(OnboardingStyle.navy)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .keyboardType(.asciiCapable)
                .onSubmit(add)
                .focused($fieldFocused)
                .onChange(of: text) { old, new in
                    let upper = Self.upperCased(new)
                    if upper != new { text = upper }
                    // A new text makes the old line wrong.
                    if Self.upperCased(old) != upper {
                        error = nil
                        finished = false
                        closing?.cancel()
                    }
                }
                .accessibilityIdentifier("referral_code_field")

            PasteButton(payloadType: String.self) { strings in
                Task { @MainActor in paste(strings.first) }
            }
            .labelStyle(.titleAndIcon)
            .buttonBorderShape(.capsule)
            .tint(OnboardingStyle.navy)
            .accessibilityIdentifier("referral_code_paste")
        }
        .padding(.leading, 18)
        .padding(.trailing, 11)
        .padding(.vertical, 8)
        .frame(minHeight: fieldHeight)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(OnboardingStyle.skyLight.opacity(0.18)))
    }

    /// Upper case for the letters of a code and a link only.
    static func upperCased(_ text: String) -> String {
        String(text.map { $0.isASCII ? Character($0.uppercased()) : $0 })
    }

    /// What a pasted text puts in the box: the code of a link or of a message, else the text itself.
    static func boxText(forPasted pasted: String) -> String {
        ReferralCode.parse(pasted) ?? upperCased(pasted.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func paste(_ string: String?) {
        if !isPreview { store.pasteTapped() }
        guard let string else { return }
        let value = Self.boxText(forPasted: string)
        pasted = value
        text = value
        error = nil
    }

    private func add() {
        guard !isPreview, !busy else { return }
        // The answer is in already: nothing is sent again.
        if finished { return dismiss() }
        guard !text.isEmpty else {
            fieldFocused = true
            return
        }
        busy = true
        let source = Self.source(of: text, request: request, pasted: pasted)
        let entered = text
        Task { @MainActor in
            defer { busy = false }
            let result = await store.submit(text: entered, source: source)
            switch result {
            case .added(openAppleNow: true):
                await openApple()
            case .added, .kept:
                dismiss()
            case .savedForLater:
                finish()
            default:
                show(ReferralCopy.CodeBox.message(for: result))
            }
        }
    }

    /// The free week: Apple's page opens at once. The sheet goes only when it opened.
    private func openApple() async {
        switch await store.startFreeMonth(source: paywallSource) {
        case .opened: dismiss()
        case .waitsForWeek: finish()
        case .offline: show(ReferralCopy.CodeBox.offline)
        case .busy: show(ReferralCopy.CodeBox.serverProblem)
        case .refused(let why): show(ReferralCopy.CodeBox.message(for: why))
        }
    }

    /// The good answer of the free week: the line N9, then the box closes.
    private func finish() {
        show(ReferralCopy.CodeBox.readyAfterFreeWeek)
        finished = true
        closing?.cancel()
        closing = Task {
            try? await Task.sleep(for: closeDelay)
            if !Task.isCancelled { dismiss() }
        }
        // After this run of "Add" ended, else the box still counts as busy.
        if tapsAddAgain { Task { add() } }
    }

    private func show(_ message: String?) {
        error = message
        if let message { AccessibilityNotification.Announcement(message).post() }
    }
}
