//
//  OnboardingTrailTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// The `onboarding.trail` install fact: the pure `OnboardingTrail` and how
/// `Usage` feeds it.
@MainActor
@Suite("OnboardingTrailTests", .serialized)
struct OnboardingTrailTests {

    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }

    private func throwawayDefaults() -> UserDefaults {
        let name = "OnboardingTrailTests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    // MARK: Pure trail

    @Test("Tokens keep their order and carry whole seconds since the start")
    func orderAndSeconds() {
        var trail = OnboardingTrail(startedAt: t0)
        trail.add("welcome", at: at(0))
        trail.add("welcome.continue", at: at(4.9))
        trail.add("photos.full", at: at(9))
        #expect(trail.tokens == ["welcome@0", "welcome.continue@4", "photos.full@9"])
        #expect(trail.line == "welcome@0>welcome.continue@4>photos.full@9")
    }

    @Test("A run of swipes is one token with a count; another token ends the run")
    func swipeCollapse() {
        var trail = OnboardingTrail(startedAt: t0)
        trail.add("completed", at: at(1))
        trail.completed(at: at(1))
        for i in 0..<14 { trail.addSwipe(at: at(10 + Double(i))) }
        #expect(trail.tokens.last == "swipe*14@10")
        trail.addFeed("delete", at: at(30))
        trail.addSwipe(at: at(31))
        #expect(Array(trail.tokens.suffix(2)) == ["delete@30", "swipe@31"], "a lone swipe has no count")
        trail.addSwipe(at: at(32))
        #expect(trail.tokens.last == "swipe*2@31")
    }

    @Test("Feed tokens are ignored before the onboarding completes")
    func feedNeedsCompletion() {
        var trail = OnboardingTrail(startedAt: t0)
        trail.add("welcome", at: at(0))
        trail.addSwipe(at: at(1))
        trail.addFeed("delete", at: at(2))
        #expect(trail.tokens == ["welcome@0"])
    }

    @Test("The trail stops at 120 tokens and ends with the truncation mark")
    func capAndTruncation() {
        var trail = OnboardingTrail(startedAt: t0)
        for i in 0..<300 { trail.add("wt.tap.delete", at: at(Double(i))) }
        #expect(trail.tokens.count == OnboardingTrail.maxTokens)
        #expect(trail.tokens.last == OnboardingTrail.truncationMark)
        #expect(!trail.isOpen)
        let before = trail.line
        trail.add("more", at: at(500))
        #expect(trail.line == before, "nothing is added after the cap")
        #expect(trail.line.count <= 4919)
    }

    @Test("The longest possible token line stays under the stated maximum")
    func maximumLength() {
        var trail = OnboardingTrail(startedAt: t0)
        let longest = String(repeating: "a", count: 60)   // cleaned to 28 characters
        for _ in 0..<200 { trail.add(longest, at: at(99_999_999)) }
        #expect(trail.line.count <= 4919)
        #expect(trail.line.count <= OnboardingTrail.hardMaxCharacters)
    }

    @Test("After the onboarding, the first session with feed use ends the trail")
    func stopsAfterFirstFeedSession() {
        var trail = OnboardingTrail(startedAt: t0)
        trail.add("welcome", at: at(0))
        trail.completed(at: at(20))
        trail.addSwipe(at: at(25))
        trail.addFeed("keep", at: at(27))
        trail.sessionEnded(at: at(30))
        #expect(trail.tokens.suffix(2) == ["keep@27", "left@30"])
        #expect(!trail.isOpen)
        let line = trail.line
        trail.sessionBegan(at: at(100))
        trail.addSwipe(at: at(101))
        trail.add("paywall.keep", at: at(102))
        #expect(trail.line == line, "a later session adds nothing")
    }

    @Test("Leaving right after completion keeps the trail open for the next session")
    func leavingBeforeFeedUseKeepsOpen() {
        var trail = OnboardingTrail(startedAt: t0)
        trail.add("welcome", at: at(0))
        trail.completed(at: at(20))
        trail.sessionEnded(at: at(21))
        #expect(trail.isOpen, "no feed use yet in the completing session")
        trail.sessionBegan(at: at(500))
        trail.addSwipe(at: at(505))
        trail.sessionEnded(at: at(520))
        #expect(!trail.isOpen)
        #expect(trail.tokens.contains("back@500"))
    }

    @Test("A session that began before the feed was used ends the trail even with no feed token")
    func sessionAfterCompletionEndsTrail() {
        var trail = OnboardingTrail(startedAt: t0)
        trail.add("welcome", at: at(0))
        trail.completed(at: at(20))
        trail.sessionEnded(at: at(21))
        trail.sessionBegan(at: at(60))
        trail.sessionEnded(at: at(65))
        #expect(!trail.isOpen)
    }

    @Test("A stored trail resumes: the same start, the next token continues the line")
    func resumeContinuation() throws {
        var trail = OnboardingTrail(startedAt: t0)
        trail.add("welcome", at: at(0))
        trail.add("welcome.continue", at: at(4))
        let data = try JSONEncoder().encode(trail)
        var again = try JSONDecoder().decode(OnboardingTrail.self, from: data)
        #expect(again == trail)
        again.sessionEnded(at: at(5))
        again.sessionBegan(at: at(3600))
        again.add("resumedAt.walkthrough", at: at(3601))
        #expect(again.line == "welcome@0>welcome.continue@4>left@5>back@3600>resumedAt.walkthrough@3601")
    }

    @Test("Tokens hold only ASCII words: no ids, no file names, no text")
    func noIdentifiers() {
        #expect(OnboardingTrail.clean("ABCD1234-0000/L0/001") == "ABCD12340000L0001")
        #expect(OnboardingTrail.clean("beach photo.mov") == "beachphoto.mov")
        #expect(OnboardingTrail.clean("caf\u{e9}\u{1F600}") == "caf")
        // Every word the events can produce is a fixed word.
        var words: [String] = []
        for screen in OnboardingScreen.allCases {
            for event in [OnboardingAnalyticsEvent.screenShown(screen), .autoSkipped(screen), .closedByUnlock(screen),
                          .screenLeft(screen, via: .continue), .screenLeft(screen, via: .skip)] {
                if let w = OnboardingTrail.word(for: event) { words.append(w) }
            }
        }
        for step in WalkthroughStep.allCases {
            for event in [OnboardingAnalyticsEvent.walkthroughStep(step), .walkthroughTap(step), .walkthroughSkip(step)] {
                if let w = OnboardingTrail.word(for: event) { words.append(w) }
            }
        }
        words += [OnboardingAnalyticsEvent.walkthroughShare(.messages), .walkthroughShare(.other), .walkthroughShareLinkTap,
                  .walkthroughShareLinkShown, .walkthroughCountTimedOut, .walkthroughMediaFailed, .walkthroughShareOpened,
                  .postPhotosStarted, .resumed, .resumedAt(.walkthrough), .walkthroughVideosFound(.threePlus)]
            .compactMap(OnboardingTrail.word(for:))
        #expect(words.count > 40)
        for word in words {
            #expect(word == OnboardingTrail.clean(word), "\(word) is not a clean word")
            #expect(word.count <= OnboardingTrail.maxWordLength, "\(word)")
        }
    }

    // MARK: Through Usage

    private func makeUsage(_ defaults: UserDefaults? = nil) -> Usage { Usage(defaults: defaults ?? throwawayDefaults()) }

    @Test("Usage writes the trail as the install fact onboarding.trail, in token order")
    func usageWritesFact() {
        let usage = makeUsage()
        usage.track(.screenShown(.welcome))
        usage.track(.screenLeft(.welcome, via: .continue))
        usage.permissionAnswered(.authorized, secondsToAnswer: 3)
        usage.track(.walkthroughStep(.delete))
        usage.track(.walkthroughSkip(.delete))
        usage.paywallShown(.keep)
        usage.purchase(.monthly, .started)
        usage.purchase(.monthly, .cancelled)
        usage.paywallClosed(.dismissed)
        usage.track(.completed)
        let line = usage.current.facts["onboarding.trail"] ?? ""
        let words = line.split(separator: ">").map { String($0.split(separator: "@")[0]) }
        #expect(words == ["welcome", "welcome.continue", "photos.full", "wt.delete", "wt.skip.delete",
                          "paywall.keep", "plan.monthly", "cancelled", "paywallClose.dismissed", "completed"])
        #expect(usage.installFact("onboarding.trail") == line, "an install fact: every later session carries it")
    }

    @Test("Usage: swipes and actions count only after completion, and collapse")
    func usageFeedTokens() {
        let usage = makeUsage()
        usage.track(.screenShown(.welcome))
        usage.swipe(mode: .videos, up: false)
        usage.action(.delete, source: .rail, mode: .videos)
        #expect(usage.installFact("onboarding.trail")?.contains("swipe") == false, "before completion")
        usage.track(.completed)
        for _ in 0..<5 { usage.swipe(mode: .videos, up: false) }
        usage.action(.delete, source: .rail, mode: .videos)
        usage.modeSwitch(to: .photos, via: .chin)
        let words = (usage.installFact("onboarding.trail") ?? "").split(separator: ">").map { String($0.split(separator: "@")[0]) }
        #expect(words == ["welcome", "completed", "swipe*5", "delete", "mode.photos"])
    }

    @Test("Usage: a feed event never starts a trail for an install that has none")
    func noTrailForOldInstall() {
        let usage = makeUsage()
        usage.swipe(mode: .videos, up: false)
        usage.action(.keep, source: .rail, mode: .videos)
        usage.paywallShown(.keep)
        #expect(usage.installFact("onboarding.trail") == nil)
    }

    @Test("Usage: a relaunch continues the same trail and the first feed session ends it")
    func usageResumeAndStop() {
        let defaults = throwawayDefaults()
        let first = makeUsage(defaults)
        first.track(.screenShown(.welcome))
        first.track(.resumedAt(.walkthrough))
        first.endSession(by: "background")
        let second = makeUsage(defaults)
        second.beginSession(cold: true)
        second.track(.walkthroughStep(.keep))
        #expect(second.installFact("onboarding.trail")?.contains("walkthrough") == true)
        second.track(.completed)
        second.swipe(mode: .videos, up: false)
        second.endSession(by: "background")
        let line = second.installFact("onboarding.trail") ?? ""
        let words = line.split(separator: ">").map { String($0.split(separator: "@")[0]) }
        #expect(words == ["welcome", "resumedAt.walkthrough", "left", "back", "wt.keep", "completed", "swipe", "left"])
        // Stopped: a third session adds nothing.
        let third = makeUsage(defaults)
        third.beginSession(cold: true)
        third.swipe(mode: .videos, up: false)
        third.paywallShown(.keep)
        #expect(third.installFact("onboarding.trail") == line)
    }
}
