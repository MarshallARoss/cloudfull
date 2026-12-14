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
    fileprivate static let outerDesignPath = designPath(inset: 0)

    /// Design units to `rect`: the box is scaled to fit and centred.
    fileprivate static func transform(for rect: CGRect) -> CGAffineTransform {
        let box = designBox
        let scale = min(rect.width / box.width, rect.height / box.height)
        let dx = rect.midX - (box.midX * scale)
        let dy = rect.midY - (box.midY * scale)
        return CGAffineTransform(translationX: dx, y: dy).scaledBy(x: scale, y: scale)
    }

    func path(in rect: CGRect) -> Path {
        let transform = Self.transform(for: rect)
        return (inset == 0 ? Self.outerDesignPath : Self.designPath(inset: inset)).applying(transform)
    }
}

/// A ring of the cloud shape. `thickness` is in design units.
struct CloudOutline: Shape {
    var thickness: CGFloat

    /// The ring in design units, per thickness. The unions and the subtraction are costly, and
    /// the app uses only a few thicknesses. `Shape.path(in:)` may run off the main thread, so a lock guards it.
    private static let cacheLock = NSLock()
    private static var cache: [CGFloat: Path] = [:]

    static func designRing(thickness: CGFloat) -> Path {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let cached = cache[thickness] { return cached }
        // The inner stroke of the outer shape: the band of the outer shape that lies within `thickness`
        // of its edge. The inner edge runs at one even distance, with round turns at the joints. (A union
        // of shrunk circles is not a true inset: near a joint it leaves a notch and a thicker rim.)
        let outer = CloudShape.outerDesignPath
        let band = outer.strokedPath(StrokeStyle(lineWidth: thickness * 2, lineCap: .round, lineJoin: .round))
        let ring = outer.intersection(band)
        cache[thickness] = ring
        return ring
    }

    /// For tests: the thicknesses held in the cache.
    static var cachedThicknesses: Set<CGFloat> {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return Set(cache.keys)
    }

    func path(in rect: CGRect) -> Path {
        Self.designRing(thickness: thickness).applying(CloudShape.transform(for: rect))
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

    /// How a change of `isOn` is drawn.
    enum FillTransition: Equatable {
        case none        // set at once
        case rise        // the fill rises from the bottom (drain: falls)
        case crossfade   // Reduce Motion: opacity only, no moving mask
    }

    /// Pure decision: which transition a change of `isOn` uses.
    static func fillTransition(animate: Bool, reduceMotion: Bool) -> FillTransition {
        guard animate else { return .none }
        return reduceMotion ? .crossfade : .rise
    }

    /// The two inputs one change handler watches, so their order never matters.
    private struct Change: Equatable {
        var token: Int
        var isOn: Bool
    }

    @State private var pendingBump: Date?
    @State private var fill: CGFloat
    /// True only while a fill, drain or crossfade runs. At rest the glyph draws one layer, with no mask.
    @State private var animating = false
    /// Tells a stale animation completion from the current one.
    @State private var generation = 0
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

    private var outline: some View {
        CloudOutline(thickness: thickness).fill(offColor)
    }

    private var cloud: some View {
        CloudShape().fill(OnboardingStyle.sky)
    }

    private var height: CGFloat { width * 544 / 834 }
    private var thickness: CGFloat { Self.outlineThickness(forWidth: width) }

    var body: some View {
        ZStack {
            if animating {
                if reduceMotion {
                    // Crossfade: the two layers trade opacity, nothing moves.
                    outline.opacity(1 - fill)
                    cloud.opacity(fill)
                } else {
                    outline.opacity(fill == 1 ? 0 : 1)
                    cloud.mask(
                        Rectangle()
                            .scaleEffect(x: 1, y: fill, anchor: .bottom)
                    )
                }
            } else if fill == 1 {
                cloud
            } else {
                outline
            }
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
            let kind = Self.fillTransition(animate: animate, reduceMotion: reduceMotion)
            generation += 1
            let mine = generation
            switch kind {
            case .none:
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    animating = false
                    fill = on ? 1 : 0
                }
            case .rise, .crossfade:
                let animation: Animation = kind == .crossfade
                    ? .easeInOut(duration: 0.25)
                    : .timingCurve(0.23, 1, 0.32, 1, duration: on ? 0.45 : 0.20)
                // Two steps, on purpose. First `animating = true`: the masked (or crossfade) layers are
                // inserted with the OLD fill. Only on the next main-queue turn does the fill change, so the
                // layers exist and SwiftUI has a value to animate from. Done in one update, the newly
                // inserted layers would simply appear at the end value, with no rise.
                animating = true
                DispatchQueue.main.async {
                    guard generation == mine else { return }
                    withAnimation(animation, completionCriteria: .logicallyComplete) {
                        fill = on ? 1 : 0
                    } completion: {
                        if generation == mine { animating = false }
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}
