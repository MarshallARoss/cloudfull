//
//  DoneForTodayPage.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// The shape shared by the two cards that go with the daily reminder.
/// The same card recipe as `FeedView.noMatchesState`: glass, a 16 pt
/// radius, and a 320 pt maximum width. It sits over a dim that blocks
/// taps on the feed beneath. `FeedView` uses the same dim for its
/// "Updating feed…" state.
private struct FeedCard<Content: View>: View {
    let identifier: String
    @ViewBuilder let content: Content

    var body: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(spacing: 10, content: { content })
                .padding(16)
                .frame(maxWidth: 320)
                .feedGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
        .transition(.opacity)
    }
}

/// The shared layout of the two last pages: a large title and one line in
/// the middle, large buttons at the bottom, on the plain background.
private struct EndPage<Title: View, Line: View, Buttons: View>: View {
    @ViewBuilder let title: Title
    @ViewBuilder let line: Line
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            // Centered text with no symbol. Nothing shows below the buttons.
            VStack(spacing: 16) {
                title
                line
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 28)
            Spacer(minLength: 0)
            VStack(spacing: 10) { buttons }
                .padding(.horizontal, 28)
                .padding(.bottom, 120)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }
}

/// The last page of a feed under "On this date." The feed shows each
/// item once, then ends, rather than scrolling forever. The title on
/// screen is "That's history."
///
/// This uses a plain layout, not a glass card. The video pager mounts it
/// as one more page; the photo feed mounts it as one full-height last row.
struct DoneForTodayPage: View {
    /// Which feed this is the end of, passed in rather than derived from
    /// a label.
    let mode: Usage.Mode
    let onReset: () -> Void
    /// Each page offers a button that switches to the other mode.
    let otherModeTitle: String
    let onGoToOtherMode: () -> Void

    var body: some View {
        EndPage {
            Text("That\u{2019}s history")
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
        } line: {
            Text("You\u{2019}ve seen everything from \(Date().formatted(.dateTime.month(.wide).day())).")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        } buttons: {
            Button("Keep scrolling", action: onReset)
                .buttonStyle(.borderedProminent)
                .accentButtonLabel()
                .controlSize(.large)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("done_today_reset")
            Button(otherModeTitle, action: onGoToOtherMode)
                .buttonStyle(.bordered)
                .controlSize(.large)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("done_today_other_mode")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("done_today_page")
        .onAppear {
            DailyReminder.shared.noteDoneForToday()
            Usage.shared.onThisDateEndReached(mode: mode)
        }
    }
}

/// The last page of a feed when everything was seen once. "Start again"
/// begins a new round.
struct SeenAllPage: View {
    let mode: Usage.Mode
    let onStartAgain: () -> Void

    var body: some View {
        EndPage {
            Text("You\u{2019}ve scrolled your\nwhole camera roll")
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.5)
                .accessibilityAddTraits(.isHeader)
        } line: {
            (mode == .videos
                ? Text("wow...I didn\u{2019}t know that was possible.\nstart again from the top\nor switch to photos")
                : Text("wow...I didn\u{2019}t know that was possible.\nstart again from the top\nor switch to videos"))
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        } buttons: {
            Button("Start again", action: onStartAgain)
                .buttonStyle(.borderedProminent)
                .accentButtonLabel()
                .controlSize(.large)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("seen_all_start_again")
            Button(mode == .videos ? String(localized: "Go to Photos") : String(localized: "Go to Videos"),
                   action: goToOtherMode)
                .buttonStyle(.bordered)
                .controlSize(.large)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("seen_all_other_mode")
        }
        // Above this size the title goes under the top row of the feed.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("seen_all_page")
        // Not counted on appear: a pager mounts this page while it is still below the screen.
    }

    /// The same action as the history page's second button.
    func goToOtherMode() {
        let other: Usage.Mode = mode == .videos ? .photos : .videos
        Usage.shared.seenAllToOtherMode(from: mode)
        Usage.shared.modeSwitch(to: other, via: .endPage)
        AppModeStore.shared.select(mode == .videos ? .photos : .videos)
    }
}

/// The one-time ask. See `DailyReminder` for when it shows and why it
/// uses a custom card rather than the system notification prompt.
/// Unlike `DoneForTodayPage`, this card shows as a modal over the
/// current feed.
struct ReminderAskCard: View {
    let onAnswer: (Bool) -> Void

    var body: some View {
        FeedCard(identifier: "reminder_ask_card") {
            Image(systemName: "bell.badge")
                .font(.system(size: 30))
                .foregroundStyle(.white)
            // The headline uses `.headline`. The subhead uses `.footnote`
            // at 85% white.
            Text("Want a daily \u{201C}On this day\u{201D}?")
                .font(.headline)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text("Once a day, sort what you shot on this date over the years. Takes a minute.")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Button("Not now") { onAnswer(false) }
                    .buttonStyle(.bordered)
                    .tint(.white)
                    .controlSize(.regular)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("reminder_ask_no")
                Button("Yes") { onAnswer(true) }
                    .buttonStyle(.borderedProminent)
                    .tint(.white)
                    .foregroundStyle(.black)
                    .controlSize(.regular)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("reminder_ask_yes")
            }
            .padding(.top, 4)
        }
    }
}
