import SwiftUI
import UIKit

/// The score as one long sheet that rises under a fixed reading line while the clock runs.
struct FlowingSheet: View {
    let document: CGPDFDocument
    /// One page per visit, from `ReadingLayout.flowing`.
    let pages: [MusicPage]
    let starts: [Double]
    let session: BackingSession
    var night = false
    var canGoBack = false
    var canGoForward = false
    let turn: (Int) -> Void
    var showPanel: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // The display link reads a running clock itself. Only a resting clock belongs to this body.
        FlowSheetView(sheet: self, reduceMotion: reduceMotion, held: session.heldVisit,
                      rest: session.playing ? nil : session.seconds)
    }
}

struct FlowSheetView: UIViewRepresentable {
    let sheet: FlowingSheet
    var reduceMotion = false
    /// A row the player turned to. It stands still until the clock reaches another row.
    var held: Int?
    /// The clock while it is paused, nil while it runs.
    var rest: Double?

    func makeUIView(context: Context) -> FlowScrollView { FlowScrollView() }
    func updateUIView(_ view: FlowScrollView, context: Context) { view.show(self) }
    static func dismantleUIView(_ view: FlowScrollView, coordinator: Void) { view.discardSheet() }
}

/// Moves finished row bitmaps. A frame never draws the PDF: a row is drawn once, before it comes into sight.
final class FlowScrollView: PaperScrollView, UIScrollViewDelegate {
    private var renderer: SheetRenderer?
    private var state: FlowSheetView?
    private var contents: [SheetRenderer.Content] = []
    private var paper = FlowPaper()
    private var flow: ScoreFlow?
    private var rows: [Int: FlowRow] = [:]
    private var fittedSize = CGSize.zero
    private var link: CADisplayLink?
    private var clock = SteadyClock()
    private var present = 0
    /// The row that was playing when a finger took the paper.
    private var dragged: Int?
    /// Distance left to glide back onto the flow after a hold.
    private var slip: CGFloat = 0
    private let marker = UIView()

    init(renderer: SheetRenderer = SheetRenderer()) {
        self.renderer = renderer
        super.init()
        delegate = self
        isAccessibilityElement = true
        accessibilityTraits = .image
        accessibilityIdentifier = "paper"
        marker.isUserInteractionEnabled = false
        marker.backgroundColor = UIColor(Color.segnoGold)
        marker.layer.cornerRadius = 1.5
        marker.layer.zPosition = 1
        addSubview(marker)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    var heldRows: [Int] { rows.keys.sorted() }
    var isRunning: Bool { link != nil }
    /// Paper coordinate that stands on the reading line.
    var position: CGFloat { contentOffset.y + paper.readingLine }

    func discardSheet() {
        stop()
        clearRows()
        state = nil
        turn = nil
        showPanel = nil
        accessibilityLabel = nil
        accessibilityCustomActions = nil
        renderer = nil
    }

    func show(_ next: FlowSheetView) {
        let previous = state
        state = next
        turn = next.sheet.turn
        showPanel = next.sheet.showPanel
        offerTurns(back: next.sheet.canGoBack, forward: next.sheet.canGoForward)
        let drawn = next.sheet.pages.map(SheetRenderer.Content.init)
        if previous?.sheet.document !== next.sheet.document || previous?.sheet.night != next.sheet.night || contents != drawn {
            contents = drawn
            fit()
        } else if previous?.sheet.starts != next.sheet.starts {
            flow = ScoreFlow(starts: next.sheet.starts, tops: paper.frames.map { Double($0.minY) })
        }
        if let rest = next.rest {
            stop()
            slip = 0
            if clock.rest(at: rest) { dragged = nil }
        } else {
            run()
            if previous?.held != next.held, let target = target { glide(to: target) }
        }
        move()
        describe()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard fittedSize != bounds.size else { return }
        fit()
        move()
        describe()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stop() } else if state != nil && state?.rest == nil { run() }
    }

    private func fit() {
        fittedSize = bounds.size
        clearRows()
        dragged = nil
        slip = 0
        guard let sheet = state?.sheet else { return }
        backgroundColor = sheet.night ? PaperTone.nightPaper : .white
        paper = FlowPaper(pages: sheet.pages, size: bounds.size, scale: traitCollection.displayScale)
        flow = ScoreFlow(starts: sheet.starts, tops: paper.frames.map { Double($0.minY) })
        contentSize = CGSize(width: bounds.width, height: paper.frames.last?.maxY ?? 0)
        // The first and the last row can both stand on the reading line.
        contentInset = UIEdgeInsets(top: paper.readingLine, left: 0,
                                    bottom: max(0, bounds.height - paper.readingLine - (paper.frames.last?.height ?? 0)), right: 0)
    }

    private func clearRows() {
        rows.values.forEach { $0.removeFromSuperview() }
        rows.removeAll()
    }

    /// The display link keeps its target. Let go of the view when SwiftUI does.
    private final class Pulse {
        weak var view: FlowScrollView?
        init(_ view: FlowScrollView) { self.view = view }
        @MainActor @objc func beat(_ link: CADisplayLink) {
            guard let view else { link.invalidate(); return }
            view.beat(after: link.targetTimestamp - link.timestamp)
        }
    }

    private func run() {
        guard link == nil, window != nil else { return }
        let link = CADisplayLink(target: Pulse(self), selector: #selector(Pulse.beat))
        // A row moves by tens of pixels a second. More frames would show the same picture again.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func stop() {
        link?.invalidate()
        link = nil
    }

    func beat(after elapsed: Double) {
        guard let session = state?.sheet.session else { return }
        if clock.advance(to: session.liveSeconds, after: elapsed, rate: session.rate) {
            dragged = nil
            slip = 0
        }
        slip *= exp(-12 * elapsed)
        if abs(slip) < 0.5 { slip = 0 }
        move()
    }

    /// Where the paper belongs now, as a content offset.
    private var target: CGFloat? {
        guard let state, let flow, let last = paper.frames.indices.last else { return nil }
        let y: CGFloat
        if let held = state.held { y = paper.frames[min(max(held, 0), last)].minY }
        else if state.reduceMotion { y = paper.frames[flow.visit(at: clock.time)].minY }
        else { y = CGFloat(flow.position(at: clock.time)) }
        return y - paper.readingLine
    }

    private func glide(to target: CGFloat) {
        let distance = contentOffset.y - target
        slip = state?.reduceMotion == true || abs(distance) > bounds.height ? 0 : distance
    }

    private func move() {
        guard let flow else { return }
        let row = flow.visit(at: clock.time)
        if row != present {
            present = row
            describe()
        }
        if let dragged {
            guard dragged != row, !isTracking, !isDecelerating else { return }
            self.dragged = nil
            if let target { glide(to: target) }
        }
        guard let target else { return }
        // Whole device pixels keep staff lines as sharp as on resting paper.
        let scale = max(1, traitCollection.displayScale)
        let y = ((target + slip) * scale).rounded() / scale
        if contentOffset.y != y { contentOffset.y = y }
        place()
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        dragged = present
        slip = 0
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if dragged != nil { place() }
    }

    /// Hold the rows in sight and half a screen around them. Ahead of time, draw one row a frame.
    private func place() {
        guard let sheet = state?.sheet, let renderer, bounds.height > 0 else { return }
        let seen = contentOffset.y..<(contentOffset.y + bounds.height)
        let kept = paper.rows(from: seen.lowerBound - bounds.height / 2, to: seen.upperBound + bounds.height / 2)
        for (index, row) in rows where !kept.contains(index) {
            row.removeFromSuperview()
            rows[index] = nil
        }
        for index in kept where rows[index] == nil {
            let frame = paper.frames[index]
            let row = FlowRow(content: contents[index], document: sheet.document, renderer: renderer, night: sheet.night)
            row.frame = frame
            insertSubview(row, at: 0)
            rows[index] = row
            if link != nil && !(frame.maxY > seen.lowerBound && frame.minY < seen.upperBound) { return }
        }
    }

    /// Runs when the row changes, not on every frame, so VoiceOver can finish a sentence.
    private func describe() {
        guard let sheet = state?.sheet, paper.frames.indices.contains(present) else { return }
        let frame = paper.frames[present]
        if let ink = contents[present].rowFrames(in: frame.size).first {
            marker.frame = CGRect(x: max(0, ink.minX - 6), y: frame.minY + ink.minY, width: 3, height: ink.height)
        }
        accessibilityLabel = localized("Score, %1$@", sheet.pages[present].label)
        accessibilityValue = localized("Current line %1$@", present + 1)
    }
}

private final class FlowRow: UIView {
    private let content: SheetRenderer.Content
    private let document: CGPDFDocument
    private let renderer: SheetRenderer
    private let night: Bool

    init(content: SheetRenderer.Content, document: CGPDFDocument, renderer: SheetRenderer, night: Bool) {
        self.content = content
        self.document = document
        self.renderer = renderer
        self.night = night
        super.init(frame: .zero)
        backgroundColor = night ? PaperTone.nightPaper : .white
        contentMode = .redraw
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func draw(_ rect: CGRect) {
        guard let image = renderer.image(document: document, content: content, size: bounds.size,
                                         scale: contentScaleFactor) else { return }
        PaperTone.draw(image, in: bounds, night: night)
    }
}
