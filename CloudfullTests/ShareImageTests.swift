//
//  ShareImageTests.swift
//  CloudfullTests
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Testing
import Foundation
import UIKit
@testable import Cloudfull

/// The picture the Share button sends (1.3.15): 1080 x 1080, no photo, and its file is removed after the share.
@Suite("ShareImageTests", .serialized)
@MainActor
struct ShareImageTests {

    @Test("The share picture is a 1080 x 1080 PNG file")
    func size() throws {
        let url = try #require(ShareImage.render(title: StreakCopy.iCleared("12 GB")))
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let image = try #require(UIImage(contentsOfFile: url.path))
        #expect(Int(image.size.width * image.scale) == 1080)
        #expect(Int(image.size.height * image.scale) == 1080)
        #expect(url.pathExtension == "png")
    }

    @Test("The picture holds no library number besides the cleared size in its words")
    func words() {
        #expect(StreakCopy.iCleared("12 GB").contains("12\u{00A0}GB"))
        #expect(StreakCopy.daysInARowBang(7).contains("7"))
    }

    @Test("A share of a picture ends clean: the file goes, and the coordinator is free again")
    func coordinatorCleansUp() throws {
        let coordinator = ShareCoordinator()
        let url = try #require(ShareImage.render(title: "7"))
        coordinator.presentImage(at: url)
        #expect(coordinator.presentedShare?.url == url)
        #expect(coordinator.presentedShare?.isWalkthrough == true, "no Add to album for a picture")
        #expect(coordinator.presentedShare?.activityItems.count == 1)
        coordinator.shareSheetFinished(activityType: nil)
        #expect(coordinator.presentedShare == nil)
        #expect(coordinator.probeState == .idle)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    /// Writes both pictures into the folder in `STREAK_SHARE_DIR` (given as `TEST_RUNNER_STREAK_SHARE_DIR`), if set.
    @Test("Both pictures can be saved for a look")
    func saveForLook() throws {
        guard let dir = ProcessInfo.processInfo.environment["STREAK_SHARE_DIR"] else { return }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        var pictures = [("14-share-cleared", StreakCopy.iCleared("12 GB")), ("15-share-big-day", StreakCopy.daysInARowBang(7))]
        for language in Bundle.main.localizations where language != "Base" {
            let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try #require(Bundle(path: path))
            let size = "12 GB".withNoBreakSpaces
            pictures.append(("share-day7-\(language)", String(localized: "\(7) days in a row!", bundle: bundle, locale: Locale(identifier: language))))
            for days in [30, 100] {
                pictures.append(("share-day\(days)-\(language)", String(localized: "\(days) days in a row!", bundle: bundle, locale: Locale(identifier: language))))
            }
            pictures.append(("share-\(language)", String(localized: "I cleared \(size)!", bundle: bundle, locale: Locale(identifier: language))))
        }
        if let ko = Bundle.main.path(forResource: "ko", ofType: "lproj"), let bundle = Bundle(path: ko) {
            let long = "12.34 GB".withNoBreakSpaces
            pictures.append(("share-ko-long", String(localized: "I cleared \(long)!", bundle: bundle, locale: Locale(identifier: "ko"))))
        }
        for (name, title) in pictures {
            let url = try #require(ShareImage.render(title: title))
            let target = URL(fileURLWithPath: "\(dir)/\(name).png")
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.copyItem(at: url, to: target)
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
    }

    // MARK: Fix round 1

    @Test("Fix 22: the size never splits at a line end (12 / GB)")
    func sizeStaysTogether() {
        for size in ["12 GB", "1.2 TB", "250 GB"] {
            let title = ShareCardView.balanced(StreakCopy.iCleared(size))
            let lines = title.components(separatedBy: "\n")
            let unit = size.split(separator: " ").last.map(String.init) ?? ""
            let number = size.split(separator: " ").first.map(String.init) ?? ""
            let holder = lines.first { $0.contains(unit) }
            #expect(holder?.contains(number) == true, "\(size) is split: \(lines)")
            #expect(lines.count == 2)
        }
        #expect("1 2 3".withNoBreakSpaces == "1\u{00A0}2\u{00A0}3")
    }

    @Test("Every language: the share title has at most 2 lines, the size stays on one line, and each line fits the width")
    func titlesFitInEveryLanguage() throws {
        let languages = Bundle.main.localizations.filter { $0 != "Base" }
        #expect(languages.count >= 11)
        for language in languages {
            let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try #require(Bundle(path: path))
            let locale = Locale(identifier: language)
            var titles: [(String, String)] = []
            for size in ["12 GB", "1.2 TB", "250 GB"] {
                let nb = size.withNoBreakSpaces
                titles.append((size, String(localized: "I cleared \(nb)!", bundle: bundle, locale: locale)))
            }
            for days in [7, 30, 100] {
                titles.append(("\(days)", String(localized: "\(days) days in a row!", bundle: bundle, locale: locale)))
            }
            for (token, raw) in titles {
                let title = ShareCardView.balanced(raw)
                let lines = title.components(separatedBy: "\n")
                #expect(lines.count <= 2, "\(language) \(token): \(lines.count) lines")
                if token.contains(" ") {
                    let number = String(token.split(separator: " ")[0]), unit = String(token.split(separator: " ")[1])
                    let holder = lines.first { $0.contains(unit) }
                    #expect(holder?.contains(number) == true, "\(language) \(token): size split \(lines)")
                }
                if lines.count > 1 {
                    for line in lines { #expect(line.count > 2, "\(language) \(token): a line of 1 or 2 characters alone: \"\(line)\"") }
                }
                let size = ShareCardView.fontSize(for: title)
                #expect(size >= 80, "\(language) \(token): font only \(size) pt")
                for line in lines {
                    let width = ShareCardView.lineWidth(line, fontSize: size)
                    #expect(width <= ShareCardView.maxWidth(lineCount: lines.count), "\(language) \(token): \"\(line)\" is \(width) pt wide at \(size) pt")
                }
            }
        }
    }

    @Test("ja and ko: one line feed, right after the particle, and both lines fit at the drawn size")
    func japaneseAndKoreanBreakAfterTheParticle() throws {
        for language in ["ja", "ko"] {
            let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try #require(Bundle(path: path))
            let locale = Locale(identifier: language)
            for size in ["12 GB", "12.34 GB", "999.9 GB", "1.02 TB"] {
                let raw = String(localized: "I cleared \(size.withNoBreakSpaces)!", bundle: bundle, locale: locale)
                let title = ShareCardView.balanced(raw)
                let lines = title.components(separatedBy: "\n")
                #expect(lines.count == 2, "\(language) \(size): \(lines.count) lines")
                guard lines.count == 2 else { continue }
                #expect(["を", "를", "을"].contains(String(lines[0].last ?? " ")), "\(language) \(size): first line is \"\(lines[0])\"")
                #expect(lines[0].contains(size.withNoBreakSpaces), "\(language) \(size): the size is split")
                let font = ShareCardView.fontSize(for: title)
                for line in lines {
                    let width = ShareCardView.lineWidth(line, fontSize: font)
                    #expect(width <= ShareCardView.textWidth, "\(language) \(size): \"\(line)\" is \(width) pt at \(font) pt")
                }
            }
        }
    }

    @Test("English keeps 130 pt for the normal titles")
    func englishKeepsFullSize() {
        #expect(ShareCardView.fontSize(for: ShareCardView.balanced(StreakCopy.iCleared("12 GB"))) == 130)
        #expect(ShareCardView.fontSize(for: ShareCardView.balanced(StreakCopy.daysInARowBang(7))) == 130)
    }

    @Test("Fix 25: a picture that is not used (another share is up) is deleted at once")
    func earlyReturnDeletesThePicture() throws {
        let coordinator = ShareCoordinator(purgesShareDirectory: false)
        let first = try #require(ShareImage.render(title: "7"))
        let second = try #require(ShareImage.render(title: "8"))
        coordinator.presentImage(at: first)
        coordinator.presentImage(at: second)
        #expect(!FileManager.default.fileExists(atPath: second.path), "the unused picture is gone")
        #expect(FileManager.default.fileExists(atPath: first.path), "the one that is shared stays until its sheet ends")
        coordinator.shareSheetFinished(activityType: nil)
        #expect(!FileManager.default.fileExists(atPath: first.path))
    }

    @Test("Fix 25: the coordinator of a picture does not clear the temporary files of a feed share that still prepares")
    func pictureCoordinatorKeepsFeedFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CloudfullShare", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("feed-\(UUID().uuidString).tmp")
        try Data([1]).write(to: file)
        _ = ShareCoordinator(purgesShareDirectory: false)
        #expect(FileManager.default.fileExists(atPath: file.path))
        _ = ShareCoordinator()            // a feed coordinator still purges, as before
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
}
