import SwiftUI

/// The app-icon cloud, drawn as a union of five circles and one rect in a
/// fixed design box. This is the shape of the Keep icon.
struct CloudShape: Shape {
    /// Shrinks every circle radius and the rect height by this many design
    /// units. Used to cut the inside out of the outline.
    var inset: CGFloat = 0

    static let designBox = CGRect(x: 100, y: 240, width: 834, height: 544)
    private static let circles: [(x: CGFloat, y: CGFloat, r: CGFloat)] = [
        (272, 612, 163), (765, 615, 160), (550, 440, 193), (340, 462, 128), (735, 468, 100)
    ]

    /// The union in design units, before it is scaled.
    static func designPath(inset: CGFloat = 0) -> Path {
        var result = Path()
        for c in circles {
            let r = c.r - inset
            guard r > 0 else { continue }
            let circle = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            result = result.isEmpty ? circle : result.union(circle)
        }
        let rectHeight = 275 - inset
        if rectHeight > 0 {
            result = result.union(Path(CGRect(x: 272, y: 500, width: 493, height: rectHeight)))
        }
        return result
    }

    /// The inset-0 union, built once. `designPath` runs path unions, which cost too much to repeat.
    private static let outerDesignPath = designPath(inset: 0)

    func path(in rect: CGRect) -> Path {
        let box = Self.designBox
        let scale = min(rect.width / box.width, rect.height / box.height)
        let dx = rect.midX - (box.midX * scale)
        let dy = rect.midY - (box.midY * scale)
        let transform = CGAffineTransform(translationX: dx, y: dy).scaledBy(x: scale, y: scale)
        return (inset == 0 ? Self.outerDesignPath : Self.designPath(inset: inset)).applying(transform)
    }
}

/// A ring of the cloud shape. `thickness` is in design units.
struct CloudOutline: Shape {
    var thickness: CGFloat

    func path(in rect: CGRect) -> Path {
        let outer = CloudShape().path(in: rect)
        let inner = CloudShape(inset: thickness).path(in: rect)
        return outer.subtracting(inner)
    }
}

/// The Keep icon: a plain cloud. Off is an outline. On is filled with the
/// sky blue. It fills from the bottom up and bounces on `bounceToken`.
struct KeepCloudGlyph: View {
    let isOn: Bool
    var width: CGFloat = Rail.glyph
    var offColor: Color = .white
    var bounceToken: Int = 0
    /// A call site bumps this on EVERY change the person's own tap or double
    /// tap makes (on and off). The fill and the drain animate only for an
    /// `isOn` change that follows a bump. Any other change (rail state load,
    /// page recycle, asset change) sets the fill at once.
    var animationToken: Int = 0

    /// How long a token bump stays valid, in seconds.
    static let bumpLifetime: TimeInterval = 1.0

    /// Pure decision: animate an `isOn` change when the token changed in this
    /// same update, or a token bump is pending and not older than `bumpLifetime`.
    static func shouldAnimate(bumpedAt: Date?, now: Date, tokenChangedNow: Bool = false) -> Bool {
        if tokenChangedNow { return true }
        guard let bumpedAt else { return false }
        let age = now.timeIntervalSince(bumpedAt)
        return age >= 0 && age <= bumpLifetime
    }

    /// Outline thickness in design units: 56 at 30 pt width and below, 30 at
    /// 150 pt and above, linear between. One smooth function of the width.
    static func outlineThickness(forWidth width: CGFloat) -> CGFloat {
        let t = min(max((width - 30) / 120, 0), 1)
        return 56 + (30 - 56) * t
    }

    /// The two inputs one change handler watches, so their order never matters.
    private struct Change: Equatable {
        var token: Int
        var isOn: Bool
    }

    @State private var pendingBump: Date?
    @State private var fill: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(isOn: Bool, width: CGFloat = Rail.glyph, offColor: Color = .white,
         bounceToken: Int = 0, animationToken: Int = 0) {
        self.isOn = isOn
        self.animationToken = animationToken
        self.width = width
        self.offColor = offColor
        self.bounceToken = bounceToken
        _fill = State(initialValue: isOn ? 1 : 0)
    }

    private var height: CGFloat { width * 544 / 834 }
    private var thickness: CGFloat { Self.outlineThickness(forWidth: width) }

    var body: some View {
        ZStack {
            CloudOutline(thickness: thickness)
                .fill(offColor)
                .opacity(fill == 1 ? 0 : 1)
            CloudShape()
                .fill(OnboardingStyle.sky)
                .mask(
                    Rectangle()
                        .scaleEffect(x: 1, y: fill, anchor: .bottom)
                )
        }
        .frame(width: width, height: height)
        .keyframeAnimator(initialValue: CGFloat(1), trigger: bounceToken) { content, scale in
            content.scaleEffect(scale)
        } keyframes: { _ in
            if reduceMotion {
                LinearKeyframe(1, duration: 0.01)
            } else {
                let curve = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.23, y: 1),
                                             endControlPoint: UnitPoint(x: 0.32, y: 1))
                LinearKeyframe(0.85, duration: 0.10, timingCurve: curve)
                LinearKeyframe(1.12, duration: 0.14, timingCurve: curve)
                SpringKeyframe(1.0, duration: 0.41, spring: .bouncy(duration: 0.35))
            }
        }
        .onChange(of: Change(token: animationToken, isOn: isOn)) { old, new in
            let tokenChanged = old.token != new.token
            if tokenChanged { pendingBump = Date() }
            guard old.isOn != new.isOn else { return }
            let animate = Self.shouldAnimate(bumpedAt: pendingBump, now: Date(), tokenChangedNow: tokenChanged)
            pendingBump = nil
            let on = new.isOn
            if animate {
                let animation: Animation = reduceMotion
                    ? .easeInOut(duration: 0.25)
                    : .timingCurve(0.23, 1, 0.32, 1, duration: on ? 0.45 : 0.20)
                withAnimation(animation) { fill = on ? 1 : 0 }
            } else {
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { fill = on ? 1 : 0 }
            }
        }
        .accessibilityHidden(true)
    }
}
