//
//  BalancedText.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// Text that wraps in balanced lines, so no line holds one or two words alone. It tries one line, then two, three and
/// four lines of nearly the same length, and takes the first that fits the width. When none fits (a very large text
/// size), the text flows free. Set the font and the colour outside.
struct BalancedText: View {
    /// The text. A link inside it (a `.link` run) keeps its attributes when the line breaks are set.
    let attributed: AttributedString
    var alignment: TextAlignment = .center

    init(text: String, alignment: TextAlignment = .center) {
        attributed = AttributedString(text)
        self.alignment = alignment
    }

    init(attributed: AttributedString, alignment: TextAlignment = .center) {
        self.attributed = attributed
        self.alignment = alignment
    }

    private var text: String { String(attributed.characters) }

    /// The text cut into `lines` lines of nearly equal length at word breaks. Nil when a line would hold fewer than
    /// 3 words (unless the text has so few words that it cannot be better), or when `lines` is 1.
    static func balanced(_ text: String, lines: Int) -> String? {
        let words = text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard lines >= 2, words.count >= 3 * lines else { return nil }
        let total = words.joined(separator: " ").count
        var out: [[String]] = [[]]
        var length = 0
        for (index, word) in words.enumerated() {
            let wordsLeft = words.count - index
            let linesLeft = lines - out.count
            // Start the next line when this line reached its share, and enough words are left for the others.
            let target = Double(total) * Double(out.count) / Double(lines)
            let reached = Double(length + word.count / 2) >= target
            if !out[out.count - 1].isEmpty, linesLeft > 0, reached, wordsLeft >= 3 * linesLeft, out[out.count - 1].count >= 3 {
                out.append([])
            }
            out[out.count - 1].append(word)
            length += word.count + 1
        }
        guard out.count == lines, out.allSatisfy({ $0.count >= 3 }) else { return nil }
        return out.map { $0.joined(separator: " ") }.joined(separator: "\n")
    }

    /// The text with the line breaks of `broken` (the same text, some spaces replaced by a line break). Every other
    /// character keeps its attributes, and so does a replaced space inside a link.
    static func applying(breaksOf broken: String, to source: AttributedString) -> AttributedString {
        let plain = Array(String(source.characters))
        let marks = Array(broken)
        guard plain.count == marks.count else { return source }
        var out = AttributedString()
        var position = 0
        var index = source.characters.startIndex
        while index < source.characters.endIndex {
            let next = source.characters.index(after: index)
            let piece = source[index..<next]
            if marks[position] == "\n", plain[position] != "\n" {
                let attributes = piece.runs.first?.attributes ?? AttributeContainer()
                out.append(AttributedString("\n", attributes: attributes))
            } else {
                out.append(AttributedString(piece))
            }
            index = next
            position += 1
        }
        return out
    }

    private func render(_ lines: Int?) -> Text {
        guard let lines, let broken = Self.balanced(text, lines: lines) else { return Text(attributed) }
        return Text(Self.applying(breaksOf: broken, to: attributed))
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            render(nil).fixedSize(horizontal: true, vertical: false)
            if Self.balanced(text, lines: 2) != nil { render(2).fixedSize(horizontal: true, vertical: false) }
            if Self.balanced(text, lines: 3) != nil { render(3).fixedSize(horizontal: true, vertical: false) }
            if Self.balanced(text, lines: 4) != nil { render(4).fixedSize(horizontal: true, vertical: false) }
            render(nil).fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(alignment)
    }
}
