//
//  OnboardingTrail.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// The ordered record of one install's first run: every onboarding tap and
/// wait, then its first feed session. It is stored as the install fact
/// `onboarding.trail`, one string of tokens joined by `>`, for example
/// `welcome@0>welcome.continue@4>photos.full@9>swipe*14@31>left@50`.
///
/// A token is a fixed word (`welcome.continue`, `wt.skip.keep`, `paid`),
/// then `@`, then the whole seconds since the onboarding started. A run of
/// swipes is one token with a count (`swipe*14`), with the time of the
/// first swipe. Any word repeated back to back collapses the same way
/// (`wt.tap.delete*12@20`), so repeated taps cannot use up the cap. A token never holds an asset id, a file name, text typed
/// by the person, or a place: every word comes from an enum's raw value,
/// and `clean` removes anything else.
///
/// The trail has three phases. `onboarding`: from the first onboarding
/// screen to its completion. `post`: the feed after completion. `stopped`:
/// frozen for good. It stops at the end of the first session in which the
/// person used the feed after the onboarding (the app goes to the
/// background), or at `maxTokens` tokens, whichever comes first. A trail
/// that hit the cap ends with the token `trunc`.
///
/// Size: a token word is at most 36 characters, the seconds at most 7
/// digits, a run count at most 4 digits (`*9999`), so a token is at most
/// 49 characters. 120 tokens and 119 separators make at most 5,999
/// characters. `line` never exceeds `hardMaxCharacters`.
struct OnboardingTrail: Codable, Equatable {
    enum Phase: String, Codable { case onboarding, post, stopped }

    /// At most this many tokens, the `trunc` mark included.
    static let maxTokens = 120
    static let truncationMark = "trunc"
    /// A guard above the proven maximum (5,999): the line is cut here at worst.
    static let hardMaxCharacters = 6000
    static let maxWordLength = 36
    static let maxSeconds = 9_999_999

    private(set) var phase: Phase = .onboarding
    /// The moment of the first token. Every token's seconds count from it.
    let startedAt: Date
    private(set) var tokens: [String] = []
    /// The word of the last token and how often it repeated back to back
    /// (1 for a single token), with the seconds of its first occurrence.
    private var lastWord: String?
    private var lastCount = 0
    private var lastSeconds = 0
    /// The app left the foreground and has not come back yet.
    private(set) var awaitingReturn = false
    /// Sessions that began after the onboarding completed.
    private(set) var sessionsSinceCompletion = 0
    /// Feed tokens (swipe, action, mode) since the onboarding completed.
    private(set) var feedTokensSinceCompletion = 0

    init(startedAt: Date) { self.startedAt = startedAt }

    var isOpen: Bool { phase != .stopped }
    var line: String {
        let joined = tokens.joined(separator: ">")
        return joined.count <= Self.hardMaxCharacters ? joined : String(joined.prefix(Self.hardMaxCharacters))
    }

    /// Keeps only ASCII letters, digits, dot and underscore, at most
    /// `maxWordLength` characters. A word from an enum is unchanged.
    static func clean(_ word: String) -> String {
        let kept = word.unicodeScalars.filter {
            ($0.value >= 48 && $0.value <= 57) || ($0.value >= 65 && $0.value <= 90)
                || ($0.value >= 97 && $0.value <= 122) || $0 == "." || $0 == "_"
        }
        return String(String.UnicodeScalarView(kept)).prefix(maxWordLength).description
    }

    private func seconds(at date: Date) -> Int {
        min(Self.maxSeconds, max(0, Int(date.timeIntervalSince(startedAt))))
    }

    /// Appends one token, or grows the run when the same word repeats back
    /// to back (`word*3@<first seconds>`). Does nothing once stopped.
    mutating func add(_ word: String, at date: Date) {
        guard phase != .stopped else { return }
        let cleaned = Self.clean(word)
        if lastWord == cleaned, lastCount > 0, !tokens.isEmpty {
            lastCount = min(lastCount + 1, 9999)
            tokens[tokens.count - 1] = "\(cleaned)*\(lastCount)@\(lastSeconds)"
            return
        }
        lastSeconds = seconds(at: date)
        append("\(cleaned)@\(lastSeconds)")
        // The cap may have replaced the token with the truncation mark.
        lastWord = tokens.last == "\(cleaned)@\(lastSeconds)" ? cleaned : nil
        lastCount = lastWord == nil ? 0 : 1
    }

    /// Appends a swipe, or grows the swipe run that is the last token.
    /// A swipe is a feed token: only after the onboarding completed.
    mutating func addSwipe(at date: Date) {
        guard phase == .post else { return }
        feedTokensSinceCompletion += 1
        add("swipe", at: date)
    }

    /// Appends an action or mode token. Only after the onboarding completed.
    mutating func addFeed(_ word: String, at date: Date) {
        guard phase == .post else { return }
        feedTokensSinceCompletion += 1
        add(word, at: date)
    }

    /// The onboarding completed: later tokens are feed tokens.
    mutating func completed(at date: Date) {
        guard phase == .onboarding else { return }
        add("completed", at: date)
        guard phase == .onboarding else { return }   // the cap may have stopped it
        phase = .post
        sessionsSinceCompletion = 0
        feedTokensSinceCompletion = 0
    }

    /// A session began. After a `left`, it adds `back`.
    mutating func sessionBegan(at date: Date) {
        guard phase != .stopped else { return }
        if awaitingReturn {
            awaitingReturn = false
            add("back", at: date)
        }
        if phase == .post { sessionsSinceCompletion += 1 }
    }

    /// The app left the foreground. Adds `left`. After the onboarding, the
    /// first session with feed use (or the first session that began after
    /// the completion) ends the trail here.
    mutating func sessionEnded(at date: Date) {
        // A second call for the same leave (the flush stamps it first) adds nothing.
        guard phase != .stopped, !awaitingReturn else { return }
        add("left", at: date)
        awaitingReturn = true
        if phase == .post, sessionsSinceCompletion > 0 || feedTokensSinceCompletion > 0 {
            phase = .stopped
        }
    }

    private mutating func append(_ token: String) {
        // One slot is kept for the truncation mark.
        if tokens.count >= Self.maxTokens - 1 {
            tokens.append(Self.truncationMark)
            phase = .stopped
            return
        }
        tokens.append(token)
    }
}

extension OnboardingTrail {
    /// The token word for one onboarding analytics event, or nil when the
    /// event adds nothing to the trail. Pure.
    static func word(for event: OnboardingAnalyticsEvent) -> String? {
        switch event {
        case .screenShown(let screen): return screen.rawValue
        case .screenLeft(let screen, let button): return "\(screen.rawValue).\(button.rawValue)"
        case .autoSkipped(let screen): return "autoSkip.\(screen.rawValue)"
        case .closedByUnlock(let screen): return "\(screen.rawValue).unlocked"
        case .postPhotosStarted: return "postPhotos"
        case .resumed: return "resumed"
        case .resumedAt(let stage): return "resumedAt.\(stage.rawValue)"
        case .walkthroughVideosFound(let found): return "videos.\(found.rawValue)"
        case .walkthroughStep(let step): return "wt.\(step.rawValue)"
        case .walkthroughTap(let step): return "wt.tap.\(step.rawValue)"
        case .walkthroughMediaFailed: return "wt.mediaFailed"
        case .walkthroughShareOpened: return "wt.shareOpened"
        case .walkthroughShare(let target): return "wt.share.\(target.rawValue)"
        case .walkthroughSkip(let step): return "wt.skip.\(step?.rawValue ?? "none")"
        case .walkthroughShareLinkShown: return "wt.linkShown"
        case .walkthroughShareLinkTap: return "wt.linkTap"
        case .walkthroughCountTimedOut: return "countTimeout"
        case .hardGateReplay: return "onboarding.replay"
        case .moneyPartFailOpen: return "moneyPart.failOpen"
        case .notificationSettingsOpened: return "notif.settings"
        case .notificationAllowedFromSettings: return "notif.allowedFromSettings"
        case .savingsDue(.skipped(let reason), _): return "savings.skip.\(reason.rawValue)"
        case .savingsYears(let years): return "savings.y\(years)"
        case .laterStarted: return "later"
        case .laterStage(let stage): return "later.\(stage.rawValue)"
        case .laterResumed(let stage): return "later.\(stage.rawValue)"
        case .laterDone: return "later.done"
        // The shown screen and "Start saving" come from `screenShown(.savings)` and `screenLeft(.savings, ...)`.
        case .savingsDue(.shown, _), .savingsStartSaving, .savingsEstimateMs, .savingsEstimateTimedOut,
             .savingsEstimateFewSamples:
            return nil
        case .completed, .replayFinished, .walkthroughStartMs, .walkthroughSecondsToEnd,
             .walkthroughSkipSeconds, .walkthroughCountMs, .walkthroughRecount:
            return nil
        }
    }

    /// True for the events that may start a trail: the first onboarding
    /// screen, or a launch that resumes an unfinished onboarding.
    static func starts(with event: OnboardingAnalyticsEvent) -> Bool {
        switch event {
        case .screenShown, .postPhotosStarted, .resumed, .resumedAt: return true
        default: return false
        }
    }
}
