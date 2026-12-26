import SwiftUI
import UIKit

/// The clock of the tab on the screen. `rest` is set while it stands still.
struct TabReading {
    let session: BackingSession
    let clock: TabClock
    let rest: Double?
}

/// Reads a resting clock here, so that a seek refreshes the paper and nothing around it.
struct TabSheetView: View {
    let session: BackingSession
    let sheet: SheetView

    var body: some View {
        var sheet = sheet
        sheet.reading = session.clock.map { TabReading(session: session, clock: $0, rest: session.playing ? nil : session.seconds) }
        return sheet
    }
}

/// Media report their time unevenly. Small differences are drawn in, so that a mark never steps back; a seek is followed at once.
struct SteadyClock {
    private static let tolerance = 0.25
    private(set) var time = 0.0

    mutating func advance(to target: Double, after elapsed: Double, rate: Double) {
        let expected = time + elapsed * rate
        time = abs(target - expected) <= Self.tolerance ? expected + (target - expected) * min(1, elapsed * 4) : target
    }

    mutating func rest(at target: Double) { time = target }
}

/// What is sounding, laid over the finished page. Only these few small views change while a tab plays.
final class TabMarks: UIView {
    private struct Shown: Equatable { let page: TabPage, marks: [TabPaper.Mark], size: CGSize, fraction: CGFloat, night: Bool }
    private var shown: Shown?
    private var played: [UIView] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityIdentifier = "tabMarks"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func clear() {
        guard shown != nil else { return }
        shown = nil
        subviews.forEach { $0.removeFromSuperview() }
        played = []
    }

    func show(_ page: TabPage, fraction: CGFloat, visit: Int, part: Double, night: Bool) {
        let next = Shown(page: page, marks: page.marks(visit: visit, part: part), size: bounds.size, fraction: fraction, night: night)
        guard next != shown else { return }
        // A note fades as the next one lights up, so that a repeated note is seen to begin again.
        let old = played, fades = shown?.page == page && shown?.night == night && !UIAccessibility.isReduceMotionEnabled
        if fades {
            UIView.animate(withDuration: 0.12, animations: { old.forEach { $0.alpha = 0 } }, completion: { _ in old.forEach { $0.removeFromSuperview() } })
        } else {
            subviews.forEach { $0.removeFromSuperview() }
        }
        shown = next
        let place = page.transform(in: bounds.size, fraction: fraction)
        played = next.marks.map { mark in
            let view = MarkView(mark, scale: place.a, night: night)
            view.center = mark.center.applying(place)
            addSubview(view)
            return view
        }
    }
}

private final class MarkView: UIView {
    private let mark: TabPaper.Mark
    private let scale: CGFloat
    private let ink: UIColor

    init(_ mark: TabPaper.Mark, scale: CGFloat, night: Bool) {
        self.mark = mark
        self.scale = scale
        ink = night ? UIColor(red: 0.64, green: 0.6, blue: 1, alpha: 1) : UIColor(red: 0.263, green: 0.22, blue: 0.792, alpha: 1)
        let text = TabPaper.measure(mark.text, mark.size)
        let size = mark.isWord || mark.isTied ? CGSize(width: text * 1.08, height: mark.size * (mark.isWord ? 1.2 : 0.9))
            : CGSize(width: max(text, mark.size * 0.7) + 9, height: mark.size * 0.84 + 7)
        super.init(frame: CGRect(x: 0, y: 0, width: ceil(size.width * scale), height: ceil(size.height * scale)))
        // An opaque view leaves a dark line where its edge falls between two pixels.
        isOpaque = false
        // An opaque ground covers the black digit below, whose edge would show around the coloured one.
        let paper: UIColor = night ? PaperTone.nightPaper : .white
        backgroundColor = mark.isWord || mark.isTied ? paper : Self.mix(ink, into: paper, night ? 0.36 : 0.2)
        layer.cornerRadius = mark.isWord || mark.isTied ? 0 : bounds.height / 2.4
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private static func mix(_ colour: UIColor, into paper: UIColor, _ part: CGFloat) -> UIColor {
        var a = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0)), b = a
        colour.getRed(&a.0, green: &a.1, blue: &a.2, alpha: &a.3)
        paper.getRed(&b.0, green: &b.1, blue: &b.2, alpha: &b.3)
        return UIColor(red: b.0 + (a.0 - b.0) * part, green: b.1 + (a.1 - b.1) * part, blue: b.2 + (a.2 - b.2) * part, alpha: 1)
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.scaleBy(x: scale, y: scale)
        TabPaper.write(mark.text, mark.size, bold: true, ink.cgColor, at: CGPoint(x: bounds.midX / scale, y: bounds.midY / scale), in: context)
    }
}
