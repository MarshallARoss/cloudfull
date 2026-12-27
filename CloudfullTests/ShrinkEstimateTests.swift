//
//  ShrinkEstimateTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
@testable import Cloudfull

@Suite("ShrinkEstimateTests")
struct ShrinkEstimateTests {

    private func mb(_ x: Double) -> Int64 { Int64(x * 1_000_000) }

    private func fps(_ current: Int64, estimated: Bool = false, duration: TimeInterval = 60, slomo: Bool = false) -> Double {
        ShrinkEstimate.assumedFrameRate(
            currentBytes: current, currentIsEstimated: estimated,
            duration: duration, isHighFrameRate: slomo
        )
    }

    private func sheet(_ current: Int64, estimated: Bool = false, duration: TimeInterval = 60, slomo: Bool = false) -> ShrinkEstimate.Sheet {
        ShrinkEstimate.sheet(
            currentBytes: current, currentIsEstimated: estimated,
            duration: duration, isHighFrameRate: slomo
        )
    }

    // MARK: - Rate

    @Test("The rate is flat up to 30 fps")
    func rateFlatUpTo30fps() {
        for rate in [24.0, 29.97, 30.0] {
            #expect(abs(ShrinkEstimate.copyBitsPerSecond(frameRate: rate) - 12_000_000) <= 1)
        }
    }

    @Test("The rate at 60 fps")
    func rateAt60fps() {
        #expect(abs(ShrinkEstimate.copyBitsPerSecond(frameRate: 60) - 17_750_000) <= 1)
    }

    @Test("The rate at 120 and 240 fps, and above")
    func rateAt120and240fps() {
        #expect(abs(ShrinkEstimate.copyBitsPerSecond(frameRate: 120) - 29_250_000) <= 1)
        #expect(abs(ShrinkEstimate.copyBitsPerSecond(frameRate: 240) - 52_250_000) <= 1)
        #expect(abs(ShrinkEstimate.copyBitsPerSecond(frameRate: 480) - 52_250_000) <= 1)
    }

    @Test("An unknown or invalid frame rate counts as 60 fps")
    func unknownRateUses60fps() {
        let values: [Double?] = [nil, 0, -5, .nan, .infinity]
        for value in values {
            #expect(abs(ShrinkEstimate.copyBitsPerSecond(frameRate: value) - 17_750_000) <= 1)
        }
    }

    @Test("The copy size covers every measured clip")
    func coversEveryMeasuredClip() {
        let rows: [(Double, Double, Int64)] = [
            (24.000, 8.00, 7_732_172), (30.000, 8.00, 8_743_629), (60.000, 8.00, 14_233_935),
            (30.000, 8.00, 8_810_695), (60.000, 8.00, 14_274_751), (30.000, 8.00, 9_579_813),
            (23.976, 8.01, 7_949_069), (30.000, 8.00, 8_145_801), (60.000, 8.00, 14_473_105),
            (24.000, 8.00, 9_161_171), (29.970, 8.01, 9_302_654), (24.000, 8.00, 8_030_184),
            (29.970, 8.01, 8_892_007)
        ]
        for (rate, seconds, outBytes) in rows {
            #expect(ShrinkEstimate.copyBytes(duration: seconds, frameRate: rate) >= outBytes)
            #expect(ShrinkEstimate.copyBytes(duration: seconds, frameRate: nil) >= outBytes)
        }
    }

    // MARK: - Class

    @Test("Apple HEVC and Dolby Vision at 24 to 30 fps are class 30")
    func appleHevcAndDolbyVision24to30AreClass30() {
        for size in [135.0, 170, 150, 190] { #expect(fps(mb(size)) == 30) }
    }

    @Test("Apple H.264 and 60 fps HEVC are class 60")
    func appleH264AndHevc60AreClass60() {
        for size in [270.0, 350, 400, 440] { #expect(fps(mb(size)) == 60) }
    }

    @Test("100 and 120 fps and ProRes are class 120")
    func apple100and120fpsAndProResAreClass120() {
        for size in [630.0, 740, 700, 800, 6000] { #expect(fps(mb(size)) == 120) }
    }

    @Test("The low limit is inclusive")
    func lowThresholdInclusive() {
        #expect(fps(210_000_000) == 30)
        #expect(fps(210_000_008) == 60)
    }

    @Test("The high limit is inclusive")
    func highThresholdInclusive() {
        #expect(fps(525_000_000) == 60)
        #expect(fps(525_000_008) == 120)
    }

    @Test("Slo-mo is class 120")
    func slomoIsClass120() {
        #expect(fps(mb(135), slomo: true) == 120)
    }

    @Test("An estimated current size is class 60")
    func estimatedCurrentIsClass60() {
        #expect(fps(mb(135), estimated: true) == 60)
        #expect(fps(mb(6000), estimated: true) == 60)
    }

    @Test("Invalid input is class 60")
    func invalidInputIsClass60() {
        for duration in [0.0, .nan, .infinity, -1] {
            #expect(fps(mb(135), duration: duration) == 60)
        }
        #expect(fps(0) == 60)
    }

    // MARK: - Sheet

    @Test("HEVC at 30 fps")
    func sheetHevc30() {
        let s = sheet(170_000_000)
        #expect(s.afterBytes == 90_000_000)
        #expect(s.savedBytes == 80_000_000)
        #expect(s.currentIsEstimated == false)
    }

    @Test("HEVC at 60 fps")
    func sheetHevc60() {
        let s = sheet(400_000_000)
        #expect(s.afterBytes == 133_125_000)
        #expect(s.savedBytes == 266_875_000)
    }

    @Test("An estimated current size uses class 60")
    func sheetEstimatedCurrentUses60() {
        let s = sheet(170_000_000, estimated: true)
        #expect(s.afterBytes == 133_125_000)
        #expect(s.savedBytes == 36_875_000)
        #expect(s.currentIsEstimated == true)
    }

    @Test("Slo-mo")
    func sheetSlomo() {
        let s = sheet(500_000_000, slomo: true)
        #expect(s.afterBytes == 219_375_000)
        #expect(s.savedBytes == 280_625_000)
    }

    @Test("An estimated current size ignores the bitrate")
    func estimatedCurrentIgnoresBitrate() {
        let s = sheet(186_624_000, estimated: true)
        #expect(s.afterBytes == 133_125_000)
        #expect(s.savedBytes == 53_499_000)
    }

    @Test("The keep rule zeroes the saving")
    func keepRuleZeroesSaving() {
        let s = sheet(100_000_000)
        #expect(s.afterBytes == 100_000_000)
        #expect(s.savedBytes == 0)
    }

    @Test("HEVC at 24 fps keeps its saving")
    func hevc24NotZeroed() {
        let s = sheet(135_000_000)
        #expect(s.afterBytes == 90_000_000)
        #expect(s.savedBytes == 45_000_000)
    }

    @Test("The copy is never above the current size")
    func copyNeverAboveCurrent() {
        let s = sheet(50_000_000)
        #expect(s.afterBytes == 50_000_000)
        #expect(s.savedBytes == 0)
    }

    @Test("The keep rule boundary is strict")
    func keepRuleBoundaryIsStrict() {
        let kept = sheet(100_000_000)
        #expect(kept.afterBytes == 100_000_000)
        #expect(kept.savedBytes == 0)
        let s = sheet(100_000_002)
        #expect(s.afterBytes == 90_000_000)
        #expect(s.savedBytes == 10_000_002)
    }

    @Test("An invalid duration shows no saving")
    func invalidDurationShowsNoSaving() {
        for duration in [0.0, -1, .nan, .infinity] {
            let s = sheet(100_000_000, duration: duration)
            #expect(s.afterBytes == 100_000_000)
            #expect(s.savedBytes == 0)
        }
    }

    @Test("A zero current size gives all zero")
    func zeroCurrentIsAllZero() {
        let s = sheet(0)
        #expect(s.currentBytes == 0)
        #expect(s.afterBytes == 0)
        #expect(s.savedBytes == 0)
    }

    @Test("A trimmed edit under-promises")
    func trimmedEditUnderPromises() {
        let s = sheet(170_000_000, duration: 10)
        #expect(fps(170_000_000, duration: 10) == 120)
        #expect(s.afterBytes == 36_562_500)
        #expect(s.savedBytes == 133_437_500)
    }

    @Test("The numbers are never negative and the rows agree")
    func neverNegativeAndRowsAgree() {
        let currents: [Int64] = [0, 1, 1_000_000, 100_000_000, 1_000_000_000, 10_000_000_000]
        for current in currents {
            for duration in [0.5, 8, 60, 600] as [TimeInterval] {
                for slomo in [false, true] {
                    for estimated in [false, true] {
                        let s = sheet(current, estimated: estimated, duration: duration, slomo: slomo)
                        #expect(s.afterBytes >= 0)
                        #expect(s.afterBytes <= current)
                        #expect(s.savedBytes >= 0)
                        #expect(s.savedBytes == current - s.afterBytes)
                    }
                }
            }
        }
    }

    @Test("A huge duration does not trap")
    func hugeDurationDoesNotTrap() {
        #expect(ShrinkEstimate.copyBytes(duration: 1e13, frameRate: 30) == Int64.max)
        let s = sheet(100_000_000, duration: 1e13)
        #expect(s.afterBytes == 100_000_000)
        #expect(s.savedBytes == 0)
    }

    @Test("The keep ratio matches the pipeline")
    func keepRatioMatchesPipeline() {
        #expect(ShrinkEstimate.keepOriginalRatio == 0.9)
    }

    @Test("Apple table rows")
    func appleTableRows() {
        let rows: [(Double, Int64, Int64)] = [
            (135, 90_000_000, 45_000_000), (170, 90_000_000, 80_000_000),
            (400, 133_125_000, 266_875_000), (630, 219_375_000, 410_625_000),
            (740, 219_375_000, 520_625_000), (150, 90_000_000, 60_000_000),
            (190, 90_000_000, 100_000_000), (440, 133_125_000, 306_875_000),
            (700, 219_375_000, 480_625_000), (800, 219_375_000, 580_625_000),
            (270, 133_125_000, 136_875_000), (350, 133_125_000, 216_875_000),
            (6000, 219_375_000, 5_780_625_000)
        ]
        for (size, after, saved) in rows {
            let s = sheet(mb(size))
            #expect(s.afterBytes == after)
            #expect(s.savedBytes == saved)
        }
    }
}
