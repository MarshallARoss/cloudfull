//
//  StatCardFit.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI
import UIKit

/// The fit rule of the blue card at the top of Settings: saved storage on the left, the cloud in the middle, the streak on
/// the right. A pure function, so the rule has unit tests.
///
/// There are four equal gaps: edge, left column, cloud, right column, edge. Each gap is 20 pt or more. A gap that would go
/// under 20 makes the cloud smaller first (from 86 pt down to 24 pt). Only when the cloud is at 24 pt do the big numbers
/// shrink (from 40 pt down to 24 pt), and only while that makes a column narrower: a caption never shrinks. A cloud under
/// 64 pt loses its word. When `fits` is false, the card puts its three parts below each other.
struct StatCardFit: Equatable {
    /// Width of the cloud.
    var cloud: CGFloat
    /// Font size of the two big numbers.
    var fontSize: CGFloat
    /// One of the four equal gaps.
    var gap: CGFloat
    /// The word "Cloudfull" under the cloud.
    var showsWord: Bool
    /// False when even the smallest cloud and numbers leave a gap under 20 pt.
    var fits: Bool

    static let maxCloud: CGFloat = 86
    static let minCloud: CGFloat = 24
    static let minGap: CGFloat = 20
    static let maxFont: CGFloat = 40
    static let minFont: CGFloat = 24
    static let wordCutoff: CGFloat = 64
    /// The bolt and its space, left of the streak number, at 40 pt.
    static let boltWidth: CGFloat = maxFont * 0.8 * 0.62 + 6

    /// One side of the card. `number` is the width of the big number at 40 pt (it grows and shrinks with the font size).
    /// `caption` is the width of the small line under it (it never shrinks).
    struct Column: Equatable {
        var number: CGFloat
        var caption: CGFloat

        func width(at fontSize: CGFloat) -> CGFloat { max(number * fontSize / StatCardFit.maxFont, caption) }
    }

    static func fit(width: CGFloat, left: Column, right: Column) -> StatCardFit {
        var size = maxFont
        while true {
            let columns = left.width(at: size) + right.width(at: size)
            let free = width - columns - 4 * minGap
            // Both columns are as wide as their captions: smaller numbers give no more room.
            let captionsOnly = left.width(at: size) <= left.caption && right.width(at: size) <= right.caption
            if free >= minCloud || size <= minFont || captionsOnly {
                let cloud = min(maxCloud, max(minCloud, free))
                let gap = max(0, (width - columns - cloud) / 4)
                return StatCardFit(cloud: cloud, fontSize: size, gap: gap, showsWord: cloud >= wordCutoff,
                                   fits: gap >= minGap - 0.01)
            }
            size -= 1
        }
    }

    /// The width of a big number (digits and unit) at 40 pt, as the card draws it.
    static func bigWidth(number: String, unit: String?) -> CGFloat {
        let big = UIFont.systemFont(ofSize: maxFont, weight: .heavy)
        var width = ceil((number as NSString).size(withAttributes: [.font: big, .kern: -1]).width)
        if let unit, !unit.isEmpty {
            let small = UIFont.systemFont(ofSize: maxFont / 2, weight: .heavy)
            width += 4 + ceil((unit as NSString).size(withAttributes: [.font: small]).width)
        }
        return width
    }

    static func captionWidth(_ text: String) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 14, weight: .semibold)]).width)
    }
}

/// The number and the unit of the saved storage in the card: whole GB from 10 GB up, one decimal under 10 GB, TB with one
/// decimal, MB and KB whole. Number and unit follow the locale (a decimal comma in German, "Go" in French, as
/// `Fmt.bytes`). Sizes are decimal.
enum StatBytes {
    enum Unit: Equatable {
        case kilobytes, megabytes, gigabytes, terabytes
    }

    struct Parts: Equatable {
        /// The size in `unit`, before the rounding to `decimals`.
        var value: Double
        var unit: Unit
        var decimals: Int
        /// The texts that the card shows.
        var number: String
        var unitText: String
    }

    static func parts(_ bytes: Int64, locale: Locale = .current) -> Parts {
        let b = Double(max(bytes, 0))
        func make(_ value: Double, _ unit: Unit, _ decimals: Int) -> Parts {
            Parts(value: value, unit: unit, decimals: decimals,
                  number: format(value, decimals: decimals, locale), unitText: unitText(unit, locale: locale))
        }
        if b == 0 { return make(0, .gigabytes, 0) }
        if b >= 999_500_000_000 { return make(b / 1e12, .terabytes, 1) }
        if b >= 9_950_000_000 { return make(b / 1e9, .gigabytes, 0) }
        if b >= 999_500_000 { return make(b / 1e9, .gigabytes, 1) }
        if b >= 999_500 { return make(b / 1e6, .megabytes, 0) }
        return make(max(b / 1e3, 1), .kilobytes, 0)
    }

    /// For VoiceOver: "48 gigabytes".
    static func spoken(_ bytes: Int64, locale: Locale = .current) -> String {
        let p = parts(bytes, locale: locale)
        let unit: UnitInformationStorage
        switch p.unit {
        case .kilobytes: unit = .kilobytes
        case .megabytes: unit = .megabytes
        case .gigabytes: unit = .gigabytes
        case .terabytes: unit = .terabytes
        }
        let formatter = MeasurementFormatter()
        formatter.locale = locale
        formatter.unitOptions = .providedUnit
        formatter.unitStyle = .long
        formatter.numberFormatter.minimumFractionDigits = p.decimals
        formatter.numberFormatter.maximumFractionDigits = p.decimals
        return formatter.string(from: Measurement(value: p.value, unit: unit))
    }

    /// The short unit of the locale ("GB", "Go"), taken from the system's byte count style.
    private static func unitText(_ unit: Unit, locale: Locale) -> String {
        let units: ByteCountFormatStyle.Units
        let sample: Int64
        switch unit {
        case .kilobytes: (units, sample) = (.kb, 5_000)
        case .megabytes: (units, sample) = (.mb, 5_000_000)
        case .gigabytes: (units, sample) = (.gb, 5_000_000_000)
        case .terabytes: (units, sample) = (.tb, 5_000_000_000_000)
        }
        let style = ByteCountFormatStyle(style: .file, allowedUnits: units, spellsOutZero: false,
                                         includesActualByteCount: false, locale: locale)
        let text = sample.formatted(style.attributed)
        return text.runs.compactMap { run -> String? in
            guard case .unit = run.byteCount else { return nil }
            return String(text[run.range].characters)
        }.joined()
    }

    private static func format(_ value: Double, decimals: Int, _ locale: Locale) -> String {
        let f = NumberFormatter()
        f.locale = locale
        f.numberStyle = .decimal
        f.minimumFractionDigits = decimals
        f.maximumFractionDigits = decimals
        return f.string(from: NSNumber(value: value)) ?? String(value)
    }
}

/// What the best streak bar in the Settings card shows. A pure function, so the rule has unit tests.
/// - `hidden`: the best streak is under 3 days.
/// - `progress`: the streak now is under the best. `fraction` is now / best, `toGo` is best minus now.
/// - `record`: the streak now is the best one (or more).
enum BestStreakBar: Equatable {
    case hidden
    case progress(fraction: Double, toGo: Int)
    case record(days: Int)

    static let minBest = 3

    static func state(current: Int, best: Int) -> BestStreakBar {
        guard best >= minBest else { return .hidden }
        if current >= best { return .record(days: current) }
        let now = max(0, current)
        return .progress(fraction: Double(now) / Double(best), toGo: best - now)
    }
}
