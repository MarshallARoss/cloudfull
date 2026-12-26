//
//  ShrinkEstimate.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// This type builds the numbers on the Shrink confirm sheet. It is pure
/// arithmetic, so tests can run it without PhotoKit.
///
/// The numbers are an estimate, and the estimate must not promise more
/// than the real shrink saves. The rate rule comes from measured exports
/// with `AVAssetExportPresetHEVC1920x1080`: 7.7 to 9.6 Mbit/s at 24 to
/// 30 fps and 14.2 to 14.5 Mbit/s at 60 fps. A safety factor sits on top
/// of those measurements, because real iPhone files (10-bit HDR) are not
/// measured.
///
/// PhotoKit gives no synchronous frame rate. So the frame rate class
/// comes from the source's real bitrate. The class limits use Apple's
/// Camera settings figures for 4K per minute: HEVC at 24, 30, 60 and
/// 120 fps is 135, 170, 400 and 740 MB. Dolby Vision is 150, 190, 440
/// and 800 MB. H.264 at 24 and 30 fps is 270 and 350 MB. A wrong class
/// is nearly always on the under-promising side. The known exception is
/// a 60 fps 4K source under 28 Mbit/s, for example a re-encoded file. It
/// can still show a saving that is somewhat too high.
enum ShrinkEstimate {

    /// This is the pipeline's keep-the-original rule. The export must be
    /// smaller than this share of the current size, or the app keeps the
    /// original.
    static let keepOriginalRatio = 0.9
    /// This is the measured upper bound for the video stream up to 30 fps.
    static let baseVideoBitsPerSecond = 10_000_000.0
    /// This is the extra video rate for each frame per second above 30.
    static let bitsPerSecondPerFrameAbove30 = 1_000_000.0 / 6
    /// This factor covers iPhone encoder output, 10-bit HDR and real
    /// camera files. It is not measured.
    static let safetyFactor = 1.15
    /// This is the audio rate in bits per second.
    static let audioBitsPerSecond = 500_000.0
    /// This is the highest frame rate the estimate uses.
    static let maxFrameRate = 240.0
    /// A source bitrate up to this value is in the 30 fps class.
    static let lowClassCeilingBitsPerSecond = 28_000_000.0
    /// A source bitrate up to this value is in the 60 fps class. A higher
    /// bitrate is in the 120 fps class.
    static let midClassCeilingBitsPerSecond = 70_000_000.0

    /// This holds the three numbers the sheet shows.
    struct Sheet: Equatable, Sendable {
        var currentBytes: Int64
        var afterBytes: Int64
        var savedBytes: Int64
        /// This is true when `currentBytes` is itself an estimate.
        var currentIsEstimated: Bool

        static let zero = Sheet(
            currentBytes: 0, afterBytes: 0, savedBytes: 0, currentIsEstimated: false
        )
    }

    /// This returns the bits per second of the 1080p copy for a frame
    /// rate. An unknown or invalid frame rate counts as 60 fps.
    static func copyBitsPerSecond(frameRate: Double?) -> Double {
        let fps: Double
        if let frameRate, frameRate.isFinite, frameRate > 0 {
            fps = min(frameRate, maxFrameRate)
        } else {
            fps = 60
        }
        let video = baseVideoBitsPerSecond
            + max(0, fps - 30) * bitsPerSecondPerFrameAbove30
        return safetyFactor * video + audioBitsPerSecond
    }

    /// This returns the estimated size of the 1080p copy in bytes. It
    /// returns 0 for an invalid duration.
    static func copyBytes(duration: TimeInterval, frameRate: Double?) -> Int64 {
        guard duration.isFinite, duration > 0 else { return 0 }
        let bits = copyBitsPerSecond(frameRate: frameRate) * duration
        let bytes = (bits / 8).rounded(.up)
        // A duration this long cannot come from PhotoKit. The guard only keeps
        // the conversion from trapping.
        guard bytes < Double(Int64.max) else { return .max }
        return Int64(bytes)
    }

    /// This returns the frame rate class (30, 60 or 120) the estimate
    /// assumes for a source. It reads the source's real bitrate. When the
    /// current size is itself an estimate, or the input is invalid, the
    /// bitrate says nothing, so the class is 60.
    static func assumedFrameRate(
        currentBytes: Int64,
        currentIsEstimated: Bool,
        duration: TimeInterval,
        isHighFrameRate: Bool
    ) -> Double {
        if isHighFrameRate { return 120 }
        guard !currentIsEstimated, currentBytes > 0,
              duration.isFinite, duration > 0 else { return 60 }
        let sourceBitsPerSecond = Double(currentBytes) * 8 / duration
        if sourceBitsPerSecond <= lowClassCeilingBitsPerSecond { return 30 }
        if sourceBitsPerSecond <= midClassCeilingBitsPerSecond { return 60 }
        return 120
    }

    /// This returns the three sheet numbers for one video. It never
    /// claims the copy is bigger than the original. When the pipeline
    /// would keep the original, the sheet shows no saving and the After
    /// size equals the current size.
    static func sheet(
        currentBytes: Int64,
        currentIsEstimated: Bool,
        duration: TimeInterval,
        isHighFrameRate: Bool
    ) -> Sheet {
        guard currentBytes > 0 else {
            return Sheet(
                currentBytes: 0, afterBytes: 0, savedBytes: 0,
                currentIsEstimated: currentIsEstimated
            )
        }
        guard duration.isFinite, duration > 0 else {
            return Sheet(
                currentBytes: currentBytes, afterBytes: currentBytes, savedBytes: 0,
                currentIsEstimated: currentIsEstimated
            )
        }
        let fps = assumedFrameRate(
            currentBytes: currentBytes,
            currentIsEstimated: currentIsEstimated,
            duration: duration,
            isHighFrameRate: isHighFrameRate
        )
        let after = min(copyBytes(duration: duration, frameRate: fps), currentBytes)
        // This is the same expression the export pipeline uses. At or above
        // this size the app keeps the original, so the real saving is 0.
        // The After size then equals the current size, so the rows agree.
        let ceiling = Int64(Double(currentBytes) * keepOriginalRatio)
        let saved = after < ceiling ? currentBytes - after : 0
        let shownAfter = saved == 0 ? currentBytes : after
        return Sheet(
            currentBytes: currentBytes, afterBytes: shownAfter, savedBytes: saved,
            currentIsEstimated: currentIsEstimated
        )
    }
}
