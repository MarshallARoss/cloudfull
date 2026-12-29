//
//  StatCardFitTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

/// The fit rule of the blue card at the top of Settings, the number text, and the plural of the best line.
@Suite("StatCardFitTests")
struct StatCardFitTests {
    private let width: CGFloat = 354
    private func col(_ number: CGFloat, _ caption: CGFloat = 88) -> StatCardFit.Column { .init(number: number, caption: caption) }

    private func gaps(_ fit: StatCardFit, _ l: StatCardFit.Column, _ r: StatCardFit.Column) -> CGFloat {
        width - l.width(at: fit.fontSize) - r.width(at: fit.fontSize) - fit.cloud
    }

    @Test("48 GB and 12 days: the biggest cloud, the biggest numbers, four equal gaps of 20 or more")
    func normal() {
        let l = col(80), r = col(75, 82)
        let fit = StatCardFit.fit(width: width, left: l, right: r)
        #expect(fit.cloud == StatCardFit.maxCloud)
        #expect(fit.fontSize == 40)
        #expect(fit.gap >= 20)
        #expect(fit.showsWord)
        #expect(fit.fits)
        #expect(abs(gaps(fit, l, r) - 4 * fit.gap) < 0.01)
    }

    @Test("1.2 TB and 1,000 days: the cloud shrinks first and the numbers stay at 40 pt")
    func big() {
        let l = col(120), r = col(130, 82)
        let fit = StatCardFit.fit(width: width, left: l, right: r)
        #expect(fit.cloud < StatCardFit.maxCloud)
        #expect(fit.cloud >= StatCardFit.minCloud)
        #expect(fit.fontSize == 40)
        #expect(fit.gap >= 20 - 0.01)
        #expect(abs(gaps(fit, l, r) - 4 * fit.gap) < 0.01)
    }

    @Test("0 GB and 1 day: short numbers, the cloud stays at 86 pt and the gaps grow")
    func small() {
        let l = col(60), r = col(40, 82)
        let fit = StatCardFit.fit(width: width, left: l, right: r)
        #expect(fit.cloud == StatCardFit.maxCloud)
        #expect(fit.fontSize == 40)
        #expect(fit.gap > 20)
    }

    @Test("A long left side only: the cloud sits nearer the short right number, with equal gaps")
    func longLeft() {
        let l = col(150), r = col(40, 82)
        let fit = StatCardFit.fit(width: width, left: l, right: r)
        #expect(fit.fontSize == 40)
        #expect(fit.gap >= 20 - 0.01)
        // The cloud starts after the left column and one gap: its middle is right of the middle of the card.
        let cloudMiddle = fit.gap + l.width(at: fit.fontSize) + fit.gap + fit.cloud / 2
        #expect(cloudMiddle > width / 2)
    }

    @Test("A long right side only: the cloud sits nearer the short left number")
    func longRight() {
        let l = col(60), r = col(160, 82)
        let fit = StatCardFit.fit(width: width, left: l, right: r)
        #expect(fit.fontSize == 40)
        let cloudMiddle = fit.gap + l.width(at: fit.fontSize) + fit.gap + fit.cloud / 2
        #expect(cloudMiddle < width / 2)
    }

    @Test("Under 64 pt the word goes away; the cloud is never under 24 pt")
    func wordAndMinimum() {
        let fit = StatCardFit.fit(width: width, left: col(150), right: col(130, 82))
        #expect(fit.cloud < StatCardFit.wordCutoff)
        #expect(!fit.showsWord)
        #expect(fit.cloud >= StatCardFit.minCloud)
    }

    @Test("So long that the numbers shrink: the cloud is at 24 pt first, and the font is 24 pt at the least")
    func numbersShrink() {
        let fit = StatCardFit.fit(width: width, left: col(190), right: col(170, 82))
        // The font shrinks in steps of 1 pt, so the cloud is at 24 pt or a few points more, never at its full size.
        #expect(fit.cloud >= StatCardFit.minCloud && fit.cloud < 40)
        #expect(fit.fontSize < 40)
        #expect(fit.fontSize >= StatCardFit.minFont)
        let absurd = StatCardFit.fit(width: width, left: col(900), right: col(900, 82))
        #expect(absurd.fontSize == StatCardFit.minFont)
        #expect(absurd.cloud == StatCardFit.minCloud)
        #expect(!absurd.fits)
    }

    @Test("The iPhone SE width (335 pt card) with 48 GB and 12 days still fits")
    func narrow() {
        let fit = StatCardFit.fit(width: 335, left: col(80), right: col(75, 82))
        #expect(fit.fits)
        #expect(fit.cloud >= StatCardFit.minCloud)
    }

    /// The number and the unit as the card shows them.
    private func shown(_ bytes: Int64, _ locale: Locale) -> String {
        let p = StatBytes.parts(bytes, locale: locale)
        return "\(p.number)|\(p.unitText)"
    }

    @Test("Number text: whole GB from 10 GB, one decimal under 10 GB, TB with one decimal, MB and KB whole")
    func numberText() {
        let en = Locale(identifier: "en_US")
        #expect(shown(48_000_000_000, en) == "48|GB")
        #expect(shown(10_000_000_000, en) == "10|GB")
        #expect(shown(9_400_000_000, en) == "9.4|GB")
        #expect(shown(1_200_000_000_000, en) == "1.2|TB")
        #expect(shown(420_000_000, en) == "420|MB")
        #expect(shown(35_000, en) == "35|kB")
        #expect(shown(0, en) == "0|GB")
        // A value that rounds up moves to the next unit, never "1,000 MB" or "10.0 GB".
        #expect(shown(999_700_000, en) == "1.0|GB")
        #expect(shown(9_980_000_000, en) == "10|GB")
        #expect(shown(999_400_000_000, en) == "999|GB")
        #expect(shown(999_600_000_000, en) == "1.0|TB")
    }

    @Test("Number text follows the locale: a decimal comma in German")
    func numberTextGerman() {
        let de = Locale(identifier: "de_DE")
        #expect(shown(1_200_000_000_000, de) == "1,2|TB")
        #expect(shown(9_400_000_000, de) == "9,4|GB")
        #expect(shown(48_000_000_000, de) == "48|GB")
    }

    @Test("The units follow the locale: Go and To in French")
    func unitsFrench() {
        let fr = Locale(identifier: "fr_FR")
        #expect(shown(48_000_000_000, fr) == "48|Go")
        #expect(shown(1_200_000_000_000, fr) == "1,2|To")
        #expect(shown(420_000_000, fr) == "420|Mo")
        #expect(shown(35_000, fr) == "35|ko")
    }

    @Test("The spoken size says the number and the unit in full")
    func spoken() {
        let en = Locale(identifier: "en_US")
        #expect(StatBytes.spoken(48_000_000_000, locale: en) == "48 gigabytes")
        #expect(StatBytes.spoken(9_400_000_000, locale: en) == "9.4 gigabytes")
        #expect(StatBytes.spoken(999_600_000_000, locale: en) == "1.0 terabytes")
        #expect(StatBytes.spoken(1_200_000_000_000, locale: Locale(identifier: "de_DE")) == "1,2 Terabyte")
    }

    @Test("Non-Latin digits: the spoken size keeps the value")
    func spokenNonLatinDigits() {
        let ar = Locale(identifier: "ar_EG")
        let parts = StatBytes.parts(9_400_000_000, locale: ar)
        #expect(parts.number == "٩٫٤")
        #expect(parts.value == 9.4)
        #expect(parts.decimals == 1)
        #expect(parts.unit == .gigabytes)
        #expect(StatBytes.spoken(9_400_000_000, locale: ar).contains("٩٫٤"))
        #expect(StatBytes.spoken(48_000_000_000, locale: ar).contains("٤٨"))
    }

    @Test("48 GB and 12 days at 343 pt with the caption of each language: the numbers stay at 40 pt")
    func everyLanguageCaption() throws {
        let languages = Bundle.main.localizations.filter { $0 != "Base" }
        #expect(languages.count >= 11)
        for language in languages {
            let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try #require(Bundle(path: path))
            let locale = Locale(identifier: language)
            let saved = StatBytes.parts(48_000_000_000, locale: locale)
            let savedCaption = bundle.localizedString(forKey: "saved all time", value: nil, table: nil)
            let dayCaption = bundle.localizedString(forKey: "days in a row", value: nil, table: nil)
            let left = col(StatCardFit.bigWidth(number: saved.number, unit: saved.unitText),
                           StatCardFit.captionWidth(savedCaption))
            let right = col(StatCardFit.boltWidth + StatCardFit.bigWidth(number: "12", unit: nil),
                            StatCardFit.captionWidth(dayCaption))
            let fit = StatCardFit.fit(width: 343, left: left, right: right)
            // The captions never make the numbers small. With no room, `fits` is false and the card stacks.
            #expect(fit.fontSize == 40, "\(language)")
            if fit.fits {
                #expect(fit.gap >= StatCardFit.minGap - 0.01, "\(language)")
            } else {
                #expect(left.width(at: 40) + right.width(at: 40) + StatCardFit.minCloud + 4 * StatCardFit.minGap > 343,
                        "\(language)")
            }
            print("STATCARD \(language) fits=\(fit.fits) cloud=\(fit.cloud) gap=\(fit.gap) | \(savedCaption) | \(dayCaption)")
        }
    }

    @Test("The best line: 1 day is singular, more days are plural")
    func bestLine() {
        #expect(StreakCopy.bestLine(1).hasSuffix("1 day"))
        #expect(StreakCopy.bestLine(30).hasSuffix("30 days"))
        #expect(StreakCopy.bestLine(30).hasPrefix("Best streak"))
    }

    @Test("Best streak bar: 12 of 30 is a bar at 40 percent, 18 days to go")
    func barProgress12of30() {
        #expect(BestStreakBar.state(current: 12, best: 30) == .progress(fraction: 0.4, toGo: 18))
    }

    @Test("Best streak bar: 29 of 30 is 1 day to go")
    func barProgress29of30() {
        let state = BestStreakBar.state(current: 29, best: 30)
        guard case .progress(let fraction, let toGo) = state else { Issue.record("not progress"); return }
        #expect(toGo == 1)
        #expect(abs(fraction - 29.0 / 30.0) < 0.0001)
    }

    @Test("Best streak bar: 30 of 30 is the record")
    func barRecord30() {
        #expect(BestStreakBar.state(current: 30, best: 30) == .record(days: 30))
    }

    @Test("Best streak bar: a best under 3 days shows no bar")
    func barHiddenUnder3() {
        #expect(BestStreakBar.state(current: 1, best: 1) == .hidden)
        #expect(BestStreakBar.state(current: 2, best: 2) == .hidden)
    }

    @Test("Best streak bar: 3 of 3 is the record, the smallest bar")
    func barRecord3() {
        #expect(BestStreakBar.state(current: 3, best: 3) == .record(days: 3))
    }

    @Test("Best streak bar: 1 of 40 is a small fraction, 39 days to go")
    func barProgress1of40() {
        #expect(BestStreakBar.state(current: 1, best: 40) == .progress(fraction: 0.025, toGo: 39))
    }

    @Test("Days to go: 1 is singular, more days are plural")
    func daysToGoPlural() {
        #expect(StreakCopy.daysToGo(1) == "1 day to go")
        #expect(StreakCopy.daysToGo(18) == "18 days to go")
    }
}
