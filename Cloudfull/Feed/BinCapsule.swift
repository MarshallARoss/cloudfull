import SwiftUI

/// The Bin capsule in the feed's top-right chrome column: an archive
/// glyph, and once something is queued, the count and an optional size
/// line below it. `FeedView.chromeColumnBinCapsule` and the onboarding
/// walk-through both draw it, so the two cannot drift.
///
/// Width is pinned to 32pt, `muteButton`'s own glass-circle width. The
/// count and size lines are clamped to that width minus 2pt on each
/// side, with `.minimumScaleFactor` so a wide figure shrinks, not clips.
struct BinCapsuleButton: View {
    let count: Int
    let sizeText: String?
    let action: () -> Void

    var body: some View {
        let capsuleWidth: CGFloat = 32
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: "archivebox.fill")
                    .font(.system(size: 15, weight: .medium))
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: capsuleWidth - 4)
                    if let sizeText {
                        Text(sizeText)
                            .font(.system(size: 9, weight: .medium))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .frame(maxWidth: capsuleWidth - 4)
                    }
                }
            }
            .foregroundStyle(.white)
            .frame(width: capsuleWidth)
            .padding(.vertical, count > 0 ? 6 : 0)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        .tint(.white)
    }
}
