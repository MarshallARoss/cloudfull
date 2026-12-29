//
//  ReferralCode.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// A friend code and its link. The app and the App Clip read them the same way.
enum ReferralCode {
    /// The 31 characters of a code: no 0, 1, I, L or O.
    static let alphabet = "23456789ABCDEFGHJKMNPQRSTUVWXYZ"
    static let length = 8
    /// The host of a friend link, `https://get.cloudfull.app/f/<CODE>`.
    static let host = "get.cloudfull.app"

    /// The code in a text: a friend link (also inside a longer message), or the code alone with any
    /// spaces and any case. Nil for everything else.
    static func parse(_ text: String) -> String? {
        codeInLink(text) ?? code(alone: text)
    }

    /// The friend link of a code. Nil when the text holds no code.
    static func link(for code: String) -> URL? {
        guard let code = parse(code) else { return nil }
        return URL(string: "https://\(host)/f/\(code)")
    }

    private static func code(alone text: String) -> String? {
        let kept = text.filter { !$0.isWhitespace }
        // ASCII first: `uppercased()` turns some other letters into letters of the alphabet.
        guard kept.count == length, kept.allSatisfy(\.isASCII) else { return nil }
        let upper = kept.uppercased()
        return upper.allSatisfy(alphabet.contains) ? upper : nil
    }

    /// Only our host and only the `/f/` path. The host must not be the end of a longer host name or a
    /// part of another address, and nothing may follow the code except a slash, a query or punctuation.
    private static let linkPattern = #"(?<![A-Za-z0-9.\-_@/])(?:https?://)?"#
        + NSRegularExpression.escapedPattern(for: host)
        + #"/f/([A-Za-z0-9]+)(?![A-Za-z0-9_\-%]|/[A-Za-z0-9_\-%])"#

    private static func codeInLink(_ text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: linkPattern, options: .caseInsensitive) else { return nil }
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range(at: 1), in: text) else { continue }
            if let code = code(alone: String(text[range])) { return code }
        }
        return nil
    }
}
