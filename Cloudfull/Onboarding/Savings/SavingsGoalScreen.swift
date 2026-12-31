//
//  SavingsGoalScreen.swift
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import SwiftUI

/// Screen 2: from the plan the person needs down to the next smaller one, as a line that falls.
struct SavingsGoalScreen: View {
    let offer: SavingsOffer
    let words: SavingsCopy
    let area: CGSize
    let shown: Bool

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var scale: CGFloat = 1

    private var spoken: String {
        words.goalSpoken(from: offer.month(offer.appleMonth), to: offer.month(offer.nextMonth))
    }

    var body: some View {
        SavingsColumn(height: area.height) {
            SavingsGap(42)
            SavingsFitted(size: typeSize.isAccessibilitySize
                          ? SavingsText.fitting(words.everyDay, size: 42 * scale, width: area.width - 2 * SavingsMetrics.inset)
                          : 42 * scale) { size in
                Text(typeSize.isAccessibilitySize ? SavingsText.wrapped(words.everyDay) : words.everyDay)
                    .font(.system(size: size, weight: .black))
                    .tracking(0)
                    .foregroundStyle(OnboardingStyle.navy)
                    .savingsLines(size, height: size * 52 / 42)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, SavingsMetrics.inset)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("onboarding_savingsGoal_title")
            // The headline and the card are one sentence: they stay together, spare height goes under the card.
            SavingsGap(22)
            SavingsGoalCard(offer: offer, words: words, shown: shown,
                            width: area.width - 2 * SavingsMetrics.inset)
                .padding(.horizontal, SavingsMetrics.inset)
                // Large text scrolls: there is no use in pressing the card together then.
                .savingsSlot(typeSize.isAccessibilitySize ? .content : .picture(minScale: 0.72))
                .accessibilityHidden(true)
            SavingsGap(88, min: 24, stretch: 1)
        }
    }
}

/// The white card: the two plans in words and the line between them. Its graph takes the height that is left.
struct SavingsGoalCard: View {
    let offer: SavingsOffer
    let words: SavingsCopy
    let shown: Bool
    /// The card's width.
    let width: CGFloat

    /// The first plan's text size: at large text no phrase is wider than the card's text.
    private var fromPlanSize: CGFloat {
        let size = 28 * bigScale
        guard typeSize.isAccessibilitySize else { return size }
        return SavingsText.fitting(words.fromPlan(offer.month(offer.appleMonth)), size: size, width: width - 39)
    }

    /// The graph's height on the designed phone.
    static let graphHeight: CGFloat = 358
    /// The last line of the second plan ends 60 above the goal.
    static var toPlanFromBottom: CGFloat { SavingsGraph.goalFromBottom + 60 }

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title) private var bigScale: CGFloat = 1
    @ScaledMetric(relativeTo: .body) private var smallScale: CGFloat = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SavingsFitted(size: fromPlanSize) { size in
                Text(flowing(words.fromPlan(offer.month(offer.appleMonth))))
                    .font(.system(size: size, weight: .black))
                    .tracking(0)
                    .foregroundStyle(OnboardingStyle.navy)
                    .savingsLines(size, height: size * 37 / 28)
            }
            .padding(EdgeInsets(top: 24, leading: 27, bottom: 0, trailing: 12))
            graph
            // Large text: the ends and the second plan go under the graph, clear of the line.
            if typeSize.isAccessibilitySize {
                ends
                    .padding(EdgeInsets(top: 0, leading: 27, bottom: 8, trailing: 23))
                toPlan
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(EdgeInsets(top: 0, leading: 27, bottom: 20, trailing: 23))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.black.opacity(0.12), lineWidth: 1))
    }

    private var graph: some View {
        SavingsGraph(time: shown ? SavingsGraph.duration : 0)
            .animation(.linear(duration: SavingsGraph.duration), value: shown)
            .overlay(alignment: .bottomTrailing) {
                if !typeSize.isAccessibilitySize {
                    GeometryReader { geo in
                        toPlan
                            .frame(maxWidth: SavingsGraph.widthRightOfCurve(in: geo.size,
                                                                            textBottom: Self.toPlanFromBottom),
                                   alignment: .trailing)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                            .padding(.trailing, SavingsGraph.textTrailing)
                            .padding(.bottom, Self.toPlanFromBottom)
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if !typeSize.isAccessibilitySize {
                    ends
                        .padding(.leading, 27)
                        .padding(.trailing, 23)
                        .padding(.bottom, 18)
                }
            }
            .frame(minHeight: 170, idealHeight: Self.graphHeight, maxHeight: Self.graphHeight)
    }

    private var ends: some View {
        HStack {
            Text(words.today)
            Spacer()
            Text(words.goal)
        }
        .font(.system(size: 15 * smallScale, weight: .semibold))
        .foregroundStyle(Color.black.opacity(0.6))
        .lineLimit(1)
        .minimumScaleFactor(SavingsMetrics.textFloor)
    }

    private func flowing(_ text: String) -> String {
        typeSize.isAccessibilitySize ? SavingsText.wrapped(text) : text
    }

    private var toPlan: some View {
        SavingsFitted(size: 16.5 * smallScale) { size in
            Text(flowing(words.toPlan(offer.month(offer.nextMonth))))
                .font(.system(size: size, weight: .black))
                .tracking(-size * 0.01)
                .foregroundStyle(OnboardingStyle.navy)
                .multilineTextAlignment(.trailing)
                .savingsLines(size, height: size * 22 / 16.5)
        }
    }
}

/// The falling line, its ground, the dashed goal line, the two dots and the flag. `time` is the seconds since the
/// motion started.
struct SavingsGraph: View, Animatable {
    var time: Double

    var animatableData: Double {
        get { time }
        set { time = newValue }
    }

    static let drawSeconds = 0.85
    static let flagStart = 0.62
    static let flagSeconds = 0.30
    static let duration = flagStart + flagSeconds
    /// The goal line is this far above the bottom of the graph.
    static let goalFromBottom: CGFloat = 94

    /// How much of the line is drawn, by length: fast at once, soft at the end (a critically damped spring).
    static func drawn(at time: Double) -> Double {
        func spring(_ u: Double) -> Double { 1 - (1 + 7.5 * u) * exp(-7.5 * u) }
        let u = time / drawSeconds
        return u >= 1 ? 1 : max(0, min(1, spring(u) / spring(1)))
    }

    /// The flag's size: it jumps a little past 1 and comes back.
    static func flagScale(at time: Double) -> Double {
        let u = (time - flagStart) / flagSeconds
        if u <= 0 { return 0 }
        if u >= 1 { return 1 }
        return max(0, 1 + 2 * pow(u - 1, 3) + pow(u - 1, 2))
    }

    /// The space right of the second plan's words, inside the card.
    static let textTrailing: CGFloat = 23

    /// The width that words on the right may take so that they stay 10 clear of the line: the line falls, so their
    /// lowest row, `textBottom` above the graph's bottom, is where it comes furthest to the right.
    static func widthRightOfCurve(in size: CGSize, textBottom: CGFloat) -> CGFloat {
        let points = curve(in: size)
        let y = size.height - textBottom
        let x = points.first { $0.y >= y }?.x ?? points.last?.x ?? 0
        return max(0, size.width - textTrailing - x - 10)
    }

    /// The points of the line, from the start to the goal.
    static func curve(in size: CGSize) -> [CGPoint] {
        let x0: CGFloat = 36, x1 = size.width - 42
        let y0: CGFloat = 32, y1 = size.height - goalFromBottom
        let end = exp(-5.2)
        return (0...140).map { i in
            let t = Double(i) / 140
            let fall = (exp(-5.2 * t) - end) / (1 - end)
            return CGPoint(x: x0 + (x1 - x0) * t, y: y1 + (y0 - y1) * fall)
        }
    }

    /// The points up to `fraction` of the line's length.
    static func part(_ points: [CGPoint], _ fraction: Double) -> [CGPoint] {
        guard fraction < 1, let first = points.first else { return points }
        let steps = zip(points, points.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        var left = steps.reduce(0, +) * fraction
        var part = [first]
        for (i, step) in steps.enumerated() {
            if step >= left {
                let t = step > 0 ? left / step : 0
                let a = points[i], b = points[i + 1]
                part.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
                break
            }
            left -= step
            part.append(points[i + 1])
        }
        return part
    }

    var body: some View {
        Canvas { context, size in
            let points = Self.curve(in: size)
            guard let start = points.first, let goal = points.last else { return }
            let line = Self.part(points, Self.drawn(at: time))
            let end = line.last ?? start
            let ground = size.height - 52

            var fill = Path()
            fill.addLines(line)
            fill.addLine(to: CGPoint(x: end.x, y: ground))
            fill.addLine(to: CGPoint(x: start.x, y: ground))
            fill.closeSubpath()
            context.fill(fill, with: .color(OnboardingStyle.skyLight.opacity(0.5)))

            var dash = Path()
            dash.move(to: CGPoint(x: 20, y: goal.y))
            dash.addLine(to: CGPoint(x: size.width - 20, y: goal.y))
            context.stroke(dash, with: .color(OnboardingStyle.navy),
                           style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 7]))

            var path = Path()
            path.addLines(line)
            context.stroke(path, with: .color(OnboardingStyle.navy),
                           style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))

            func dot(_ point: CGPoint) {
                let circle = Path(ellipseIn: CGRect(x: point.x - 9, y: point.y - 9, width: 18, height: 18))
                context.fill(circle, with: .color(.white))
                context.stroke(circle, with: .color(OnboardingStyle.navy), lineWidth: 5)
            }
            dot(start)

            let scale = Self.flagScale(at: time)
            if scale > 0 {
                var flag = context
                flag.translateBy(x: goal.x, y: goal.y - 6)
                flag.scaleBy(x: scale, y: scale)
                var pole = Path()
                pole.move(to: .zero)
                pole.addLine(to: CGPoint(x: 0, y: -40))
                flag.stroke(pole, with: .color(OnboardingStyle.navy), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                var pennant = Path()
                pennant.addLines([CGPoint(x: 1, y: -40), CGPoint(x: 29, y: -40), CGPoint(x: 22, y: -31),
                                  CGPoint(x: 29, y: -22), CGPoint(x: 1, y: -22)])
                pennant.closeSubpath()
                flag.fill(pennant, with: .color(OnboardingStyle.navy))
            }
            dot(end)
        }
    }
}
