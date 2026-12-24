import SwiftUI

/// The sign in pen order: `letter` and `slash` are how much of each stroke is drawn, 0 to 1.
struct SegnoDrawing: View {
    var letter: CGFloat = 1
    var slash: CGFloat = 1
    var dots = [true, true]
    let size: CGFloat

    private struct Stroke: Shape {
        enum Part { case letter, slash }
        let part: Part

        func path(in rect: CGRect) -> Path {
            let scale = rect.width / SegnoGeometry.grid
            return Path(part == .letter ? SegnoGeometry.letter : SegnoGeometry.slash)
                .applying(CGAffineTransform(translationX: rect.midX, y: rect.midY).scaledBy(x: scale, y: scale))
        }
    }

    var body: some View {
        let unit = size / SegnoGeometry.grid
        ZStack {
            ZStack {
                line(.letter, upTo: letter, width: SegnoGeometry.letterWidth * unit, color: .segnoCream)
                line(.slash, upTo: slash, width: SegnoGeometry.channelWidth * unit, color: .black)
                    .blendMode(.destinationOut)
                line(.slash, upTo: slash, width: SegnoGeometry.slashWidth * unit, color: .segnoCream)
            }
            .compositingGroup()
            ForEach(0..<2, id: \.self) { index in
                Circle().fill(Color.segnoGold)
                    .frame(width: SegnoGeometry.dotRadius * 2 * unit, height: SegnoGeometry.dotRadius * 2 * unit)
                    .scaleEffect(dots[index] ? 1 : 0.2).opacity(dots[index] ? 1 : 0)
                    .offset(x: (index == 0 ? -1 : 1) * SegnoGeometry.dotOffset * unit)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func line(_ part: Stroke.Part, upTo end: CGFloat, width: CGFloat, color: Color) -> some View {
        Stroke(part: part).trim(from: 0, to: end)
            .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }
}

/// Shown once per launch over the library while it loads. A tap skips it.
struct Splash: View {
    let finish: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var letter: CGFloat = 0
    @State private var slash: CGFloat = 0
    @State private var dots = [false, false]
    @State private var named = false

    var body: some View {
        VStack(spacing: 14) {
            SegnoDrawing(letter: letter, slash: slash, dots: dots, size: 176)
            SegnoWordmark(size: 32).foregroundStyle(Color.segnoCream)
                .opacity(named ? 1 : 0)
        }
        // Centre on the whole screen, not on what a side toolbar or the status bar leaves over.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.segnoInk)
        .ignoresSafeArea()
        // Ink is dark in both appearances, so the gold on it takes its dark-appearance value.
        .environment(\.colorScheme, .dark)
        .contentShape(Rectangle())
        .onTapGesture(perform: finish)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(localized("Segno start screen"))
        .accessibilityHint(localized("Tap to go straight to My scores"))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("splash")
        .onAppear(perform: play)
    }

    /// A UI test keeps the splash up until it taps, because the test runner waits out animations before it looks.
    private var staysUntilTapped: Bool {
        #if DEBUG && targetEnvironment(simulator)
        ProcessInfo.processInfo.environment["TABTURN_TEST_HOLD_SPLASH"] != nil
        #else
        false
        #endif
    }

    private func play() {
        let leave = staysUntilTapped ? {} : finish
        guard !reduceMotion else {
            letter = 1
            slash = 1
            dots = [true, true]
            withAnimation(.easeOut(duration: 0.6)) { named = true } completion: { leave() }
            return
        }
        withAnimation(.easeInOut(duration: 0.55)) { letter = 1 } completion: {
            withAnimation(.easeOut(duration: 0.22)) { slash = 1 } completion: {
                withAnimation(.spring(duration: 0.26, bounce: 0.45)) { dots[0] = true }
                withAnimation(.spring(duration: 0.26, bounce: 0.45).delay(0.13)) { dots[1] = true }
                withAnimation(.easeOut(duration: 0.4).delay(0.2)) { named = true } completion: { leave() }
            }
        }
    }
}
