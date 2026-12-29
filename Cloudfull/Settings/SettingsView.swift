//
//  SettingsView.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import StoreKit
import SwiftUI

/// The third chin-nav destination. A plain `List` in the style of the
/// Photos app. This view mounts its own `ChinNavigation` with
/// `bottomBand: 0`. Settings has no 9:16 stage, so the switcher sits on
/// the bottom safe area.
struct SettingsView: View {
    /// No row on this screen writes this key. `PhotoFeedView` reads it
    /// once, in its `.task`, to seed the session-only `isLiveOn` toggle
    /// (`live_toggle`).
    @AppStorage("settings.liveDefaultOn") private var liveDefaultOn = true
    /// Stores true for muted. The "Open unmuted" row shows the inverse.
    /// `CloudfullApp.init()` and `PermissionGateView` read this key as
    /// "muted".
    @AppStorage("settings.openMuted") private var openMuted = false
    @AppStorage(KeepsAlbum.settingKey) private var keepsAlbum = true
    /// Mirrored-layout round: the owner's own "Left-handed controls"
    /// setting, shown in `preferencesSection` below. Only takes effect with
    /// no system bar at all — see `DuoLayout.isMirrored`'s own comment.
    /// Default OFF: a regular iPhone's layout must stay pixel-identical
    /// until the owner turns this on themselves.
    @AppStorage("settings.leftHandedControls") private var leftHandedControls = false
    /// `.onAppear` sets this from the current Home Screen icon, so the
    /// row always shows the icon in use.
    @State private var appIcon: AppIconChoice = .blue
    /// Which mode a cold launch lands in. `AppModeStore` reads this once
    /// at launch to pick the first mode. A quick action overrides it for
    /// that launch.
    @AppStorage(AppModeStore.openModeKey) private var openMode = AppMode.videos.rawValue
    /// The daily "On this date" reminder.
    @ObservedObject private var reminder = DailyReminder.shared
    /// The daily streak and its own reminder (1.3.15).
    @ObservedObject private var streak = StreakStore.shared
    @ObservedObject private var streakReminder = StreakReminder.shared
    /// Backs `accessSection` below: the unlock status row, and the
    /// Unlock / Manage Subscription / Buy Lifetime / Restore rows that
    /// depend on it.
    @ObservedObject private var entitlements = Entitlements.shared
    #if DEBUG
    /// Backs the DEBUG-only "Access override" picker in
    /// `diagnosticsSection`.
    @ObservedObject private var accessOverride = AccessOverride.shared
    #endif
    @State private var freeSpaceText = "…"
    /// Owns the tip jar's product list and purchase state. `TipJar` is an
    /// `ObservableObject`, like the rest of this file's stores, so it is
    /// a `@StateObject` rather than plain `@State`: that is what makes a
    /// `@Published` change (a load finishing, a purchase starting)
    /// invalidate this view.
    @StateObject private var tipJar = TipJar()
    /// Shows the thank-you alert after a successful tip purchase.
    @State private var showTipThankYou = false
    /// Backs `settings_manage_subscription`'s `.manageSubscriptionsSheet`.
    @State private var showManageSubscriptions = false
    /// After a lifetime purchase while a monthly plan still renews: the same prompt as the old paywall's.
    @State private var showCancelTrialAlert = false
    /// Backs `settings_restore`'s outcome alert.
    @State private var showRestoreAlert = false
    @State private var restoreAlertMessage = ""
    #if DEBUG
    /// Backs the DEBUG-only "Diagnostics readouts" row at the bottom.
    @ObservedObject private var diagnostics = DiagnosticsSwitch.shared
    #endif

    /// The vertical bar's edge on the iPhone Duo's closed screen; `nil`
    /// on a regular iPhone, on the open Duo, and on anything below iOS
    /// 27.1 (this plain stored property's default). Mirrors
    /// `FeedView.toolbarVerticalEdge`/`PhotoFeedView.toolbarVerticalEdge`
    /// — see `FeedView`'s own comment for why `ToolbarVerticalEdgeReader`,
    /// not a plain `@Environment(\.toolbarVerticalEdge)` property, is
    /// what writes this.
    ///
    /// Review follow-up (R5 chin pass): added so this screen can read
    /// `DuoLayout.photosChinCenter`, the same chin anchor `FeedView`
    /// and `PhotoFeedView` already do — this screen had no `DuoLayout`
    /// of its own before, which is why its chin used to jump to a
    /// different spot than the other two tabs on the Duo.
    @State private var toolbarVerticalEdge: HorizontalEdge?
    /// Fed to `DuoLayout.current` below, the same as
    /// `FeedView.horizontalSizeClass`/`verticalSizeClass`.
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.purchase) private var purchase
    @Environment(\.openURL) private var openURL
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    /// `DuoLayout.current`, behind the `#available` check its own
    /// declaration requires. Returns `DuoLayout.none` on anything below
    /// iOS 27.1 — the "no Duo furniture" value, which keeps `body`'s own
    /// `photosChinCenter`/`railAlignedTopClamp` reads `nil` there,
    /// same as before this screen had a `DuoLayout` at all. Mirrors
    /// `FeedView.resolvedDuoLayout`/`PhotoFeedView.resolvedDuoLayout`; no
    /// `HingeReader` mounted here, the same as `PhotoFeedView` — this
    /// screen has no tent/nightstand concept either, the one pose that
    /// needs the hinge (see `DuoLayout.classify`).
    private func resolvedDuoLayout(rootProxy: GeometryProxy) -> DuoLayout {
        if #available(iOS 27.1, *) {
            return DuoLayout.current(
                proxy: rootProxy,
                toolbarVerticalEdge: toolbarVerticalEdge,
                horizontalSizeClass: horizontalSizeClass,
                verticalSizeClass: verticalSizeClass,
                hinge: nil,
                hingeDegrees: nil,
                leftHandedControls: leftHandedControls
            )
        }
        return .regularPhone(leftHandedControls: leftHandedControls)
    }

    var body: some View {
        // Review follow-up (R5 chin pass): wraps the whole screen, the
        // same root `GeometryReader` pattern `FeedView.body`/
        // `PhotoFeedView.body` already use, so this screen's own
        // `ChinNavigation` can read the same live
        // `safeAreaTop`/`safeAreaBottom`/window-size geometry theirs do
        // — not a second, parallel measurement of it. `rootProxy` does
        // not ignore the safe area (neither of those two does either),
        // so `windowSize` reconstructs the true window from it the same
        // way `FeedView.body`'s own `windowSize` does.
        GeometryReader { rootProxy in
            let safeAreaTop = rootProxy.safeAreaInsets.top
            let safeAreaBottom = rootProxy.safeAreaInsets.bottom
            let windowSize = CGSize(
                width: rootProxy.size.width + rootProxy.safeAreaInsets.leading + rootProxy.safeAreaInsets.trailing,
                height: rootProxy.size.height + safeAreaTop + safeAreaBottom
            )
            let duoLayout = resolvedDuoLayout(rootProxy: rootProxy)
            ZStack(alignment: .bottomTrailing) {
                // Zero-size; only ever updates `toolbarVerticalEdge`
                // above. See `FeedView`'s identical helper for why the
                // read is confined to this small view instead of a
                // plain `@Environment` property on this view itself.
                if #available(iOS 27.1, *) {
                    ToolbarVerticalEdgeReader { toolbarVerticalEdge = $0 }
                }
                NavigationStack {
                    // Each section is its own computed property. One `body`
                    // holding every `Section` inline was slow enough for
                    // SourceKit to give up type-checking it; splitting the
                    // list this way keeps each piece small for the compiler.
                    List {
                        appHeaderSection
                        streakSection
                        reminderSection
                        preferencesSection(duoLayout: duoLayout)
                        storageSection
                        accessSection
                        assistanceSection
                        otherProjectsSection
                        tipJarSection   // last (owner, 2026-11-04)
                        #if DEBUG
                        diagnosticsSection
                        #endif
                        versionSection
                    }
                    .accessibilityIdentifier("settings_root")     // set on the List itself; this identifier must not change
                    // Switches are green by default. The tint makes them
                    // use the accent color, like the buttons and links.
                    .tint(.accentColor)
                    // Catches every `Link` on this screen in one place, so a
                    // new link row needs no new gesture wiring to be counted.
                    // Always lets the system open the URL; this only observes.
                    .environment(\.openURL, OpenURLAction { url in
                        if let link = SettingsLinks.link(for: url) {
                            Usage.shared.settingsLinkTapped(link)
                        }
                        return .systemAction
                    })
                    // `appHeader` already shows the name and icon at the
                    // top. An inline title keeps the name from showing
                    // twice.
                    .navigationBarTitleDisplayMode(.inline)
                    // The switcher stays expanded on Settings and floats
                    // over the bottom 90 points. Without this margin, the
                    // last rows (Version, Diagnostics) sit under it and
                    // cannot be tapped.
                    .contentMargins(.bottom, 96, for: .scrollContent)
                }
                // `railAlignedCenter` was `DuoLayout.railAlignedChinCenter`
                // (review follow-up) — `nil` on a regular iPhone, same as
                // before this change. Owner review items C/D3/D6: Settings
                // has no bottom deck, so `railAlignedChinCenter`'s own
                // `.laptop` branch (pose 6) sent it to the Videos deck
                // spot (600, 706) with the fold clamp — a spot that does
                // not exist on Settings. `photosChinCenter` is
                // `PhotoFeedView`'s own identical fix for the very same
                // fault (Photos has no deck either): `.laptop` falls back
                // to pose 5's own bottom-trailing point instead, and the
                // new 1H landscapeRight branch (code change 3) lifts the
                // chin clear of the real camera on every frame, the same
                // as on Photos. `railAlignedTopClamp` is `nil` to match —
                // that clamp exists only for the laptop deck's own fold,
                // which Settings never uses either.
                // Review fix (fold-on-bottom): `isMirrored` straight
                // through used to anchor the switcher on the WRONG side
                // in the 1H closed-landscape sub-pose, the same
                // `toolbarVerticalEdge` misreport `photosChinCenter`'s
                // own `x` already corrects for — `photosChinIsMirrored`
                // is that same correction, for the switcher's own
                // anchor/growth side. See its own comment.
                ChinNavigation(bottomBand: 0,
                               railAlignedCenter: duoLayout.photosChinCenter(safeAreaTop: safeAreaTop, safeAreaBottom: safeAreaBottom, containerSize: windowSize),
                               railAlignedTopClamp: nil,
                               safeAreaBottom: safeAreaBottom,
                               isMirrored: duoLayout.photosChinIsMirrored(containerSize: windowSize))
            }
            .onAppear {
                Usage.shared.settingsOpened()
                appIcon = AppIconChoice.current   // read the actual icon; do not assume the stored choice took effect
            }
            .task {
                let gb = await Task.detached(priority: .utility) { Usage.freeSpaceGB() }.value
                // The reading is recorded as is; only the shown number takes the region's decimal mark.
                let shown = Double(gb)?.formatted(.number.precision(.fractionLength(1)).grouping(.never)) ?? gb
                freeSpaceText = gb == "?" ? "—" : String(localized: "\(shown) GB")
            }
            .task {
                await tipJar.load()
            }
            .onChange(of: openMode) { _, _ in Usage.shared.settingChanged("defaultTab") }
            .onChange(of: openMuted) { _, _ in Usage.shared.settingChanged("openMuted") }
            .onChange(of: reminder.isEnabled) { _, _ in Usage.shared.settingChanged("dailyReminder") }
            .onChange(of: reminder.time) { _, _ in Usage.shared.settingChanged("dailyReminderHour") }
            .onChange(of: streakReminder.time) { _, _ in Usage.shared.settingChanged("streakReminderTime") }
            // Analytics only — see `FeedView`'s identical `onChange`.
            // Known limit: this screen passes `hinge: nil` to
            // `resolvedDuoLayout`. Tent is only detected on the Videos
            // tab; a tent that starts while Photos or Settings shows
            // reads as `1H` until Videos reports it.
            .onChange(of: Usage.PoseInput(pose: duoLayout.pose, landscape: windowSize.width > windowSize.height,
                                          barLeading: duoLayout.barEdge == .leading, windowWidth: Int(windowSize.width),
                                          seesHinge: false),
                      initial: true) { _, input in Usage.shared.poseReported(input) }
            .alert("Thank you!", isPresented: $showTipThankYou) {
                Button("OK") {}
            } message: {
                Text("Your tip helps keep Cloudfull going.")
            }
            .alert("", isPresented: $showRestoreAlert) {
                Button(PaywallCopy.alertOK, role: .cancel) {}
                    .accessibilityIdentifier("settings_restore_alert")
            } message: {
                Text(restoreAlertMessage)
            }
            #if DEBUG
            // `-cloudfull-debug-cancel-alert`: shows the cancel-monthly alert at once (a UI test checks that its
            // button opens the Manage Subscriptions sheet), and a probe tells whether the sheet was requested.
            .onAppear {
                if ProcessInfo.processInfo.arguments.contains("-cloudfull-debug-cancel-alert") { showCancelTrialAlert = true }
            }
            .overlay(alignment: .topLeading) {
                Color.clear.frame(width: 1, height: 1).accessibilityIdentifier("manage_sheet_requested_\(showManageSubscriptions ? 1 : 0)")
            }
            #endif
            .alert("", isPresented: $showCancelTrialAlert) {
                Button(PaywallCopy.cancelTrialButton) {
                    showManageSubscriptions = true
                    entitlements.manageSubscriptionsOpened()
                    Usage.shared.upgradePromptCancelTapped()
                    entitlements.clearPaywall()   // releases the prompt hold
                }
                .accessibilityIdentifier("settings_cancel_trial_alert")
                Button(PaywallCopy.alertOK, role: .cancel) { entitlements.clearPaywall() }   // also releases the prompt hold
            } message: {
                Text(PaywallCopy.cancelTrialPrompt)
            }
            // `.manageSubscriptionsSheet` needs the subscription group id
            // to scope itself to the Cloudfull Unlock group; falls back to
            // the whole-app overload until the monthly product has loaded.
            .modifier(ManageSubscriptionsSheetModifier(
                isPresented: $showManageSubscriptions,
                subscriptionGroupID: entitlements.subscriptionGroupID
            ))
        }
    }

    // MARK: - Sections

    // An inset grouped `List` draws each `Section` as a card. Clear the
    // row background, insets, and separator so the header sits on the
    // page and not in a card.
    private var appHeaderSection: some View {
        Section {
            appHeader
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
        }
    }

    // The streak: days in a row and the best one. Right below the header.
    private var streakSection: some View {
        Section {
            HStack {
                Text(StreakCopy.daysInARowRow)
                Spacer()
                HStack(spacing: 4) {
                    StreakBolt(size: 14)
                    Text(streak.current.formatted()).fontWeight(.semibold).monospacedDigit()
                }
                .accessibilityHidden(true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(StreakCopy.daysInARowRow), \(streak.current)")
            .accessibilityIdentifier("settings_streak_current")
            HStack {
                Text(StreakCopy.bestStreakRow)
                Spacer()
                Text(StreakCopy.daysLabel(streak.best)).foregroundStyle(.secondary).monospacedDigit()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(StreakCopy.bestStreakRow), \(StreakCopy.daysLabel(streak.best))")
            .accessibilityIdentifier("settings_streak_best")
        } header: {
            Text(StreakCopy.streak)
        }
    }

    // The daily reminder fires once a day, at a time the user picks.
    // Turning it on is what asks iOS for permission; the app never asks
    // at launch.
    private var reminderSection: some View {
        Section {
            Toggle("Daily \u{201C}On this date\u{201D}", isOn: Binding(
                get: { reminder.isEnabled },
                set: { on in
                    if on { Task { await reminder.enable() } } else { reminder.disable() }
                }
            ))
            .accessibilityIdentifier("settings_reminder_enabled")
            if reminder.isEnabled {
                DatePicker("Time", selection: $reminder.time, displayedComponents: .hourAndMinute)
                    .accessibilityIdentifier("settings_reminder_time")
            }
            Toggle(StreakCopy.streakReminder, isOn: Binding(
                get: { streakReminder.switchShowsOn },
                set: { on in
                    if on { Task { await streakReminder.enable() } } else { streakReminder.disable() }
                }
            ))
            .accessibilityIdentifier("settings_streak_reminder_enabled")
            if streakReminder.switchShowsOn {
                DatePicker("Time", selection: $streakReminder.time, displayedComponents: .hourAndMinute)
                    .accessibilityIdentifier("settings_streak_reminder_time")
            }
            if reminder.isDenied || streakReminder.isDenied {
                Button("Turn on notifications in iOS Settings") {
                    Usage.shared.settingsOpenIOSSettingsTapped()
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .accessibilityIdentifier("settings_reminder_open_ios_settings")
            }
        } header: {
            Text("Reminder")
        }
    }

    // Default tab and Open unmuted apply at launch. Add keeps and App
    // icon are one-time choices. One section holds all five, with the
    // left-handed toggle last (its old "Layout" section merged here,
    // owner 2026-11-04).
    /// Preferences, including the left-handed toggle that used to be its
    /// own "Layout" section (owner, 2026-11-03: "combine layout and
    /// preferences"). The toggle only shows on a regular iPhone.
    private func preferencesSection(duoLayout: DuoLayout) -> some View {
        let isDuo = duoLayout.pose != .regularPhone || DuoLayout.seenFoldable
        return Section {
            Picker("Default tab", selection: $openMode) {
                Text("Videos").tag(AppMode.videos.rawValue)
                Text("Photos").tag(AppMode.photos.rawValue)
            }
            .accessibilityIdentifier("settings_open_mode")
            // The row shows the inverse of `openMuted`. Do not rename
            // the key, the `openMutedSetting` analytics field, or the
            // `settings_open_muted` identifier.
            Toggle("Open unmuted", isOn: Binding(
                get: { !openMuted },
                set: { openMuted = !$0 }
            ))
            .accessibilityIdentifier("settings_open_muted")
            Toggle("Add keeps to an album", isOn: $keepsAlbum)
                .accessibilityIdentifier("settings_keeps_album")
                .onChange(of: keepsAlbum) { _, _ in Usage.shared.settingChanged("keepsAlbum") }
            Picker("App icon", selection: $appIcon) {
                ForEach(AppIconChoice.allCases) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            .accessibilityIdentifier("settings_app_icon")
            .onChange(of: appIcon) { _, choice in AppIconChoice.apply(choice) }
            // Language: iOS keeps the per-app language choice in the app's page in the iOS Settings app.
            Button {
                Usage.shared.settingsLanguageTapped()
                AppSettingsOpener.open()
            } label: {
                HStack {
                    Text("Language")
                    Spacer()
                    Text(AppLanguageName.current)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Image(systemName: "arrow.up.right")
                        .foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("settings_language")
            // Left-handed: moves the rail, the chin, and the stage's own
            // alignment to the LEADING edge wherever `DuoLayout.isMirrored`
            // reads it. Hidden on the Duo (owner, 2026-10-12), where it
            // has no effect; the same foldable signal the mirror rule uses.
            if !isDuo {
                Toggle("Left-handed controls", isOn: $leftHandedControls)
                    .accessibilityIdentifier("settings_left_handed_controls")
                    .onChange(of: leftHandedControls) { _, _ in Usage.shared.settingChanged("leftHandedControls") }
            }
        } header: {
            Text("Preferences")
        }
    }

    // This screen shows free space because that is the app's declared
    // reason for reading it (privacy reason code 85F4.1). The `.task`
    // reads it off the main thread each time the view appears.
    private var storageSection: some View {
        Section("Storage") {
            HStack {
                Text("Free space on this iPhone")
                Spacer()
                Text(freeSpaceText)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("settings_free_space")
            // Read-only. The app has no sync engine, so the status is
            // always "Local only".
            HStack {
                Text("iCloud sync")
                Spacer()
                Text("Local only")
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("settings_icloud_status")
        }
    }

    // Shows the unlock status, and whichever of Unlock / Manage
    // Subscription / Buy Lifetime / Restore applies to it.
    private var accessSection: some View {
        Section(PaywallCopy.settingsSectionHeader) {
            accessStatusRow
            if entitlements.hasLiveSubscription {
                Button(PaywallCopy.settingsRowManageSubscription) {
                    showManageSubscriptions = true
                    entitlements.manageSubscriptionsOpened()
                }
                .accessibilityIdentifier("settings_manage_subscription")
            }
            if isMonthlyAccess {
                Button(PaywallCopy.settingsRowBuyLifetime) {
                    // Apple's purchase sheet straight away, no paywall screen.
                    guard !entitlements.isBuyingLifetime else { return }
                    Task {
                        let outcome = await entitlements.buyLifetimeDirectly { try await purchase($0, options: AdEvents.purchaseOptions()) }
                        if case .successCancelTrialPrompt? = outcome { showCancelTrialAlert = true }
                        // A missing plan, a failed or unverified purchase and Ask to Buy each say so.
                        if let message = Entitlements.lifetimeFeedback(for: outcome) {
                            restoreAlertMessage = message
                            showRestoreAlert = true
                        }
                    }
                }
                .disabled(entitlements.isBuyingLifetime)
                .accessibilityIdentifier("settings_buy_lifetime")
            }
            if entitlements.access != .fork {
                Button(PaywallCopy.settingsRowRestore) {
                    Task {
                        let outcome = await entitlements.restore()
                        switch outcome {
                        case .restored: restoreAlertMessage = PaywallCopy.restoreRestored
                        case .nothingFound: restoreAlertMessage = PaywallCopy.restoreNothingFound
                        case .failed: restoreAlertMessage = PaywallCopy.restoreFailed
                        case .cancelled: return   // the user backed out; nothing to say
                        }
                        showRestoreAlert = true
                    }
                }
                .disabled(entitlements.isRestoring)
                .accessibilityIdentifier("settings_restore")
            }
        }
    }

    private var isMonthlyAccess: Bool {
        if case .monthly = entitlements.access { return true }
        return false
    }

    /// The status line, plus up to two secondary lines: a payment
    /// warning (grace period or billing retry), and a note for a
    /// lifetime owner whose old monthly subscription is still live.
    private var accessStatusRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(accessStatusText)
            if showsPaymentWarning {
                Text(PaywallCopy.settingsStatusPaymentWarning)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if showsLifetimeStillRenewing {
                Text(PaywallCopy.settingsStatusLifetimeStillRenewing)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings_access_status")
    }

    private var showsPaymentWarning: Bool {
        entitlements.subscriptionStatus?.state == .inGracePeriod || entitlements.subscriptionStatus?.state == .inBillingRetryPeriod
    }

    private var showsLifetimeStillRenewing: Bool {
        // Only a plan that will charge again. A cancelled plan stays
        // "live" until its paid month ends, but nothing is left to stop.
        guard entitlements.access == .lifetime,
              case .verified(let renewalInfo)? = entitlements.subscriptionStatus?.renewalInfo else { return false }
        return renewalInfo.willAutoRenew
    }

    private var accessStatusText: String {
        switch entitlements.access {
        case .locked: return PaywallCopy.settingsStatusNone
        case .unknown: return PaywallCopy.settingsStatusUnknown
        case .monthly(let expiresAt, let isTrial, let willAutoRenew, _):
            let dateText = expiresAt?.formatted(date: .abbreviated, time: .omitted) ?? ""
            if isTrial { return String(format: PaywallCopy.settingsStatusTrial, dateText) }
            if willAutoRenew { return String(format: PaywallCopy.settingsStatusMonthlyRenews, dateText) }
            return String(format: PaywallCopy.settingsStatusMonthlyCancelled, dateText)
        case .lifetime: return PaywallCopy.settingsStatusLifetime
        case .legacy: return PaywallCopy.settingsStatusLegacy
        case .fork: return String(localized: "Open-source build")   // not owner copy: this only shows in a fork, which the owner never ships
        #if DEBUG
        case .debugUnlocked: return "Debug: unlocked"
        #endif
        }
    }

    // The first-run onboarding has six screens. After the user grants
    // access, only this section can show them again: one button replays
    // all six, then returns to Settings. The links after the button
    // (website, contact, privacy policy, and public source code) each
    // open Safari.
    private var assistanceSection: some View {
        Section("Assistance") {
            Button("Show onboarding again") {
                Usage.shared.showOnboardingAgainTapped()
                OnboardingFlowStore.shared.startReplay()
            }
            .accessibilityIdentifier("settings_reset_onboarding")
            Link(destination: SettingsLinks.website) {
                linkRow(String(localized: "Cloudfull website"))
            }
            .accessibilityIdentifier("settings_website")
            Button {
                Usage.shared.settingsRateTapped()
                openURL(SettingsLinks.rate)
            } label: {
                linkRow(String(localized: "Rate Cloudfull on the App Store"))
            }
            .accessibilityIdentifier("settings_rate")
            Link(destination: SettingsLinks.support) {
                linkRow(String(localized: "Contact"))
            }
            .accessibilityIdentifier("settings_support")
            Link(destination: SettingsLinks.privacy) {
                linkRow(String(localized: "Privacy policy"))
            }
            .accessibilityIdentifier("settings_privacy")
            Link(destination: SettingsLinks.terms) {
                linkRow(PaywallCopy.settingsRowTerms)
            }
            .accessibilityIdentifier("settings_terms")
            Link(destination: SettingsLinks.sourceCode) {
                linkRow(String(localized: "Contribute to the source code"))
            }
            .accessibilityIdentifier("settings_source_code")
        }
    }

    // An optional Apple In-App Purchase tip. Tips are consumables:
    // StoreKit grants no entitlement for one, so this section has
    // nothing to unlock or restore.
    private var tipJarSection: some View {
        Section {
            tipJarContent
        } header: {
            Text("Tip jar")
        }
    }

    // Other apps by the same developer.
    private var otherProjectsSection: some View {
        Section("Check out Marshall’s other projects") {
            Link(destination: SettingsLinks.feelsMusic) {
                linkRow("Feels Music")
            }
            .accessibilityIdentifier("settings_project_feels")
            Link(destination: SettingsLinks.guestBets) {
                linkRow("GuestBets")
            }
            .accessibilityIdentifier("settings_project_guestbets")
            Link(destination: SettingsLinks.carlyAndTheUniverse) {
                linkRow("Carly and the Universe")
            }
            .accessibilityIdentifier("settings_project_carly")
            Link(destination: SettingsLinks.tabzTech) {
                linkRow("Tabz Tech")
            }
            .accessibilityIdentifier("settings_project_tabztech")
            Link(destination: SettingsLinks.barkBarkBark) {
                linkRow("BarkBarkBark")
            }
            .accessibilityIdentifier("settings_project_barkbarkbark")
            Link(destination: SettingsLinks.instagram) {
                linkRow("Instagram: @marshallaross")
            }
            .accessibilityIdentifier("settings_project_instagram")
        }
    }

    #if DEBUG
    // DEBUG only. The toggle keeps diagnostics readouts on across
    // relaunches, which includes a relaunch from the Home Screen.
    private var diagnosticsSection: some View {
        Section {
            Toggle(isOn: $diagnostics.isOn) { Text(verbatim: "Diagnostics readouts") }
                .accessibilityIdentifier("settings_diagnostics")
            // Exercises every paywall/access state with no sandbox
            // purchase. See `AccessOverride`'s own doc comment.
            Picker(selection: $accessOverride.value) {
                ForEach(AccessOverride.Value.allCases, id: \.self) { value in
                    Text(value.rawValue.capitalized).tag(value)
                }
            } label: {
                Text(verbatim: "Access override")
            }
            .accessibilityIdentifier("settings_debug_access")
            .onChange(of: accessOverride.value) { _, _ in
                Task { await Entitlements.shared.refresh() }
            }
        }
    }
    #endif

    // The version is not a setting, so it is centered footnote text in
    // the footer of the last section, as in Apple's apps.
    private var versionSection: some View {
        Section {
            EmptyView()
        } footer: {
            Text(versionText)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("settings_version")
        }
    }

    // MARK: - App header

    private var appHeader: some View {
        // Centered, and the screen's only title.
        VStack(spacing: 10) {
            appIconView
            Text(verbatim: "Cloudfull")
                .font(.title2.weight(.semibold))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }

    /// Shows the app icon, or a placeholder glyph if no image loads.
    @ViewBuilder
    private var appIconView: some View {
        if let appIconImage {
            Image(uiImage: appIconImage)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
            // No icon image loaded.
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 64))
                .foregroundStyle(.white)
                .frame(width: 88, height: 88)
                .glassEffect(.regular, in: Circle())
        }
    }

    /// Tries three lookups in order: the preview image for the selected
    /// icon, then "AppIcon", then "AppIconPreview". `actool` compiles the
    /// appiconset into `Assets.car`, so these loose preview PNGs are the
    /// reliable source for the icon currently in use.
    private var appIconImage: UIImage? {
        UIImage(named: appIcon.previewResource) ?? UIImage(named: "AppIcon") ?? UIImage(named: "AppIconPreview")
    }

    /// One outbound-link row, used by the "Assistance" and "Check out Marshall’s
    /// other projects" sections: the title, then an outbound-link
    /// glyph, as in Apple's Settings app.
    private func linkRow(_ title: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Image(systemName: "arrow.up.right")
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Tip jar

    /// The tip jar section's body: a loading row while `TipJar.load()`
    /// runs, one segmented row of all three products once loaded, or a
    /// plain "not available" row. A StoreKit failure never hides the
    /// rest of this list; it only leaves this one section with a quiet
    /// row.
    @ViewBuilder
    private var tipJarContent: some View {
        switch tipJar.state {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("settings_tip_jar")
        case .unavailable:
            Text("Tips are not available right now.")
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("settings_tip_unavailable")
        case .loaded(let products):
            tipSegmentRow(products)
        }
    }

    /// One row, split into three equal-width segments, one per product.
    /// A thin divider marks the seam between segments; the whole row
    /// shares one rounded outline in the accent color, like a plain
    /// segmented control.
    private func tipSegmentRow(_ products: [Product]) -> some View {
        HStack(spacing: 0) {
            ForEach(0..<products.count, id: \.self) { index in
                if index > 0 {
                    Rectangle()
                        .fill(Color.accentColor.opacity(0.35))
                        .frame(width: 1, height: 20)
                }
                tipSegmentButton(products[index])
            }
        }
        .disabled(tipJar.purchasingID != nil)
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.accentColor, lineWidth: 1)
        )
        .accessibilityIdentifier("settings_tip_jar")
    }

    /// One segment of `tipSegmentRow`: a price-only label in plain
    /// accent-colored text. This control draws its own outline instead
    /// of `.borderedProminent`, so it needs no black-label workaround.
    private func tipSegmentButton(_ product: Product) -> some View {
        let label = tipLabel(for: product)
        return Button {
            purchaseTip(product)
        } label: {
            Text(label)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentColor)
        .accessibilityIdentifier(tipRowIdentifier(for: product))
        .accessibilityLabel("Tip \(label)")
    }

    /// The price alone, for example "$1" or "$10", with no trailing
    /// ".00". Uses the product's own currency and locale, so this reads
    /// correctly outside the US too.
    private func tipLabel(for product: Product) -> String {
        product.price.formatted(product.priceFormatStyle.precision(.fractionLength(0...2)))
    }

    /// Maps a product id's last dot-separated part to its row identifier:
    /// `com.cloudfull.app.tip.10` becomes `settings_tip_10`.
    private func tipRowIdentifier(for product: Product) -> String {
        let suffix = product.id.split(separator: ".").last.map(String.init) ?? product.id
        return "settings_tip_\(suffix)"
    }

    /// Starts a tip purchase and shows the thank-you alert on success.
    /// Runs as its own `Task` so the button action stays synchronous.
    private func purchaseTip(_ product: Product) {
        Task {
            let outcome = await tipJar.purchase(product)
            if case .success = outcome {
                Haptics.tap()
                showTipThankYou = true
            }
        }
    }

    /// Formats as "Version 1.0 (1)". Falls back to "—" for either half
    /// when a debug scheme's Info.plist omits it.
    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return String(localized: "Version \(short) (\(build))")
    }
}

/// The URLs shown in the "Assistance" and "Check out Marshall’s other projects"
/// sections, kept in one place so each one only needs fixing once.
private enum SettingsLinks {
    static let website = URL(string: "https://cloudfull.app")!
    static let support = URL(string: "https://cloudfull.app/support/")!
    /// The App Store's write-review page. Not mapped in `link(for:)`: the row counts `settings.rate.tapped` itself.
    static let rate = URL(string: "https://apps.apple.com/app/id6816547769?action=write-review")!
    static let privacy = URL(string: "https://cloudfull.app/privacy/")!
    static let terms = URL(string: "https://cloudfull.app/terms/")!
    static let sourceCode = URL(string: "https://github.com/MarshallARoss/cloudfull")!
    static let feelsMusic = URL(string: "https://feelsmusic.com/")!
    static let guestBets = URL(string: "https://guestbets.com/")!
    static let carlyAndTheUniverse = URL(string: "https://www.carlyandtheuniverse.com/")!
    static let tabzTech = URL(string: "https://tabztech.com/")!
    static let barkBarkBark = URL(string: "https://barkbarkbark.app/")!
    static let instagram = URL(string: "https://www.instagram.com/marshallaross/")!

    /// Maps a tapped URL back to its fixed link name, for the `OpenURLAction`
    /// on the Settings list. `nil` for any URL not in this file — none is
    /// ever counted under a raw string.
    static func link(for url: URL) -> Usage.SettingsLink? {
        switch url {
        case website: return .website
        case support: return .contact
        case privacy: return .privacy
        case terms: return .terms
        case sourceCode: return .sourceCode
        case feelsMusic: return .feelsMusic
        case guestBets: return .guestBets
        case carlyAndTheUniverse: return .carlyAndTheUniverse
        case tabzTech: return .tabzTech
        case barkBarkBark: return .barkBarkBark
        case instagram: return .instagram
        default: return nil
        }
    }
}

/// The name of the language the app shows now, in that language (for example "Deutsch").
enum AppLanguageName {
    static var current: String { name(forLanguageCode: Bundle.main.preferredLocalizations.first ?? "en") }

    /// Capitalized as iOS does in the Settings app: "español", "Deutsch" start with a capital letter.
    static func name(forLanguageCode code: String) -> String {
        let locale = Locale(identifier: code)
        let name = locale.localizedString(forIdentifier: code) ?? locale.localizedString(forLanguageCode: code) ?? code
        return name.prefix(1).capitalized(with: locale) + name.dropFirst()
    }
}
