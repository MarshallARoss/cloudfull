//
//  ReferralGiftBoxTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import SwiftUI
import UIKit
@testable import Cloudfull

/// The animated gift box (spec 5.1): the pure "state at time t", and a few pixels of the drawing.
@Suite("ReferralGiftBoxTests")
@MainActor
struct ReferralGiftBoxTests {
    /// Every frame of the 60 fps film, and the end.
    private static let frames = (0..<276).map { Double($0) / 60 } + [GiftBoxState.duration]

    @Test("The start: the box waits above its place, closed, with no cloud")
    func start() {
        for time in [0.0, GiftBoxState.fallStart] {
            let state = GiftBoxState.at(time)
            #expect(state.boxDrop == -520)
            #expect(state.boxRotation == 0)
            #expect(state.boxScaleY == 1)
            #expect(state.lidAngle == 0)
            #expect(state.cloud == nil)
        }
        #expect(GiftBoxState.at(-1) == GiftBoxState.at(0))
    }

    @Test("The landing: it falls faster and faster, then it is squashed; the cloud leaves at the jump")
    func land() {
        let falling = stride(from: GiftBoxState.fallStart, to: GiftBoxState.landing, by: 0.01)
            .map { GiftBoxState.at($0).boxDrop }
        #expect(falling == falling.sorted())
        let landed = GiftBoxState.at(GiftBoxState.landing)
        #expect(landed.boxDrop == 0)
        #expect(abs(landed.boxScaleY - 0.87) < 0.0001)
        #expect(landed.boxScaleX > 1)

        #expect(GiftBoxState.at(GiftBoxState.jump - 0.001).cloud == nil)
        let out = GiftBoxState.at(GiftBoxState.jump)
        #expect(out.cloud?.x == 75)
        #expect(out.cloud?.y == 125)
        #expect(out.cloud?.behindBox == true)
        #expect(out.lidBehindBody)
        let highest = Self.frames.compactMap { GiftBoxState.at($0).cloud?.y }.min() ?? 0
        #expect(abs(highest - (125 - GiftBoxState.jumpHeight)) < 1)
    }

    @Test("The end: the lid is closed and the cloud stands in front of the box")
    func end() throws {
        let state = GiftBoxState.at(GiftBoxState.duration)
        #expect(state == GiftBoxState.at(100))
        #expect(state.boxDrop == 0)
        #expect(state.boxRotation == 0)
        #expect(abs(state.boxScaleY - 1) < 0.0001)
        #expect(abs(state.lidAngle) < 0.01)
        #expect(!state.lidBehindBody)
        #expect(abs(state.shadeOpacity - 0.12) < 0.001)
        let cloud = try #require(state.cloud)
        #expect(cloud.x == 142)
        #expect(cloud.y == 190)
        #expect(cloud.rotation == 0)
        #expect(abs(cloud.scaleY - 1) < 0.013)
        #expect(!cloud.behindBox)
    }

    @Test("Nothing is ever cut off, and at the end everything is inside the box of the view")
    func neverOutside() {
        for time in Self.frames {
            let state = GiftBoxState.at(time)
            for part in state.partBounds {
                #expect(GiftBoxState.stage.contains(part), "t = \(time): \(part)")
                if time >= 2.5 { #expect(GiftBoxState.frame.contains(part), "t = \(time): \(part)") }
            }
        }
    }

    @Test("Reduce Motion shows only the last frame")
    func reduceMotion() {
        for elapsed in [nil, 0, 0.7, 100] as [Double?] {
            #expect(GiftBoxState.time(elapsed: elapsed, reduceMotion: true) == GiftBoxState.duration)
        }
        #expect(GiftBoxState.time(elapsed: nil, reduceMotion: false) == 0)
        #expect(GiftBoxState.time(elapsed: -0.1, reduceMotion: false) == 0)
        #expect(GiftBoxState.time(elapsed: 0.7, reduceMotion: false) == 0.7)
        #expect(GiftBoxState.time(elapsed: 100, reduceMotion: false) == GiftBoxState.duration)
    }

    @Test("The clock starts at the first frame after the first drawn picture, so a slow first drawing cuts no fall")
    func clockStartsAtTheFirstPicture() throws {
        let clock = GiftBoxClock()
        let appeared = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(clock.elapsed(at: appeared) == nil)
        #expect(clock.elapsed(at: appeared + 2) == nil)
        #expect(clock.start == nil)
        clock.pictureDrawn()
        #expect(clock.elapsed(at: appeared + 2.1) == 0)
        clock.pictureDrawn()
        let later = try #require(clock.elapsed(at: appeared + 2.6))
        #expect(abs(later - 0.5) < 0.001)

        var drawings = 0
        let renderer = ImageRenderer(content: GiftBoxPicture(state: .at(0), onDraw: { drawings += 1 }))
        _ = renderer.cgImage
        #expect(drawings > 0, "the drawing does not say that it was made")
    }

    @Test("The drawing: white ribbon, light sky box, the app's cloud in front")
    func drawing() async throws {
        let mascot = try #require(UIImage(named: "OnboardingMascot"))
        #expect(abs(mascot.size.height / mascot.size.width
                    - GiftBoxState.cloudSize.height / GiftBoxState.cloudSize.width) < 0.001)

        let sky = [0x81, 0xD3, 0xFE]
        let last = try await pixels(at: GiftBoxState.duration)
        #expect(last.width == 260)
        #expect(last.height == 294)
        // Points of the design, 24 above the top of the picture.
        expect(last, x: 130, y: 224, is: [255, 255, 255])
        expect(last, x: 60, y: 224, is: [0x9E, 0xDD, 0xFE])
        expect(last, x: 165, y: 254, is: [0xF4, 0xF4, 0xF4])
        expect(try await pixels(at: 0), x: 130, y: 224, is: sky)

        // To look at: the jump and the end, as the simulator draws them.
        for time in [1.7, GiftBoxState.duration] {
            let png = try #require(UIImage(cgImage: picture(at: time, scale: 3)).pngData())
            Attachment.record(png, named: "giftbox-\(Int(time * 10)).png")
        }
    }

    private func picture(at time: Double, scale: CGFloat = 1) throws -> CGImage {
        let renderer = ImageRenderer(content: GiftBoxPicture(state: .at(time)).background(OnboardingStyle.sky))
        renderer.scale = scale
        return try #require(renderer.cgImage)
    }

    private struct Pixels {
        let width: Int
        let height: Int
        let bytes: [UInt8]
    }

    /// The picture as RGBA bytes, the top row first. The first canvas of a new simulator process can come back
    /// empty while the system builds its drawing code, so an empty (not opaque) picture is read again.
    private func pixels(at time: Double) async throws -> Pixels {
        var result = Pixels(width: 0, height: 0, bytes: [])
        for _ in 0..<50 {
            let image = try picture(at: time)
            var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let context = try #require(CGContext(data: &bytes, width: image.width, height: image.height,
                                                 bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                                 space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            result = Pixels(width: image.width, height: image.height, bytes: bytes)
            if bytes[3] == 255 { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        return result
    }

    private func expect(_ image: Pixels, x: Int, y: Int, is color: [Int], line: Int = #line) {
        let start = (y * image.width + x) * 4
        let found = image.bytes[start..<start + 3].map(Int.init)
        #expect(zip(found, color).allSatisfy { abs($0 - $1) <= 5 }, "(\(x), \(y)) is \(found), line \(line)")
    }
}
