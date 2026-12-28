import SwiftUI
import UIKit

enum PaperTone: String, CaseIterable {
    case light, dark, system

    var title: String {
        switch self {
        case .light: localized("Light")
        case .dark: localized("Dark")
        case .system: localized("Match device")
        }
    }

    func isNight(in scheme: ColorScheme) -> Bool {
        self == .dark || (self == .system && scheme == .dark)
    }

    static let nightPaper = UIColor(red: 0.04, green: 0.04, blue: 0.07, alpha: 1)
    static let nightInk = UIColor(red: 0.93, green: 0.90, blue: 0.84, alpha: 1)

    /// Night paper inverts the cached bitmap while drawing, so both tones share one cache entry:
    /// white minus the page, tinted to warm ink, then lifted to the night paper colour.
    @MainActor static func draw(_ image: CGImage, in bounds: CGRect, night: Bool) {
        guard night else { return UIImage(cgImage: image).draw(in: bounds) }
        UIColor.white.setFill()
        UIRectFill(bounds)
        UIImage(cgImage: image).draw(in: bounds, blendMode: .difference, alpha: 1)
        nightInk.setFill()
        UIRectFillUsingBlendMode(bounds, .multiply)
        nightPaper.setFill()
        UIRectFillUsingBlendMode(bounds, .screen)
    }
}

struct SheetView: UIViewRepresentable {
    let document: CGPDFDocument
    let page: MusicPage
    var night = false
    var highlightedVisit: Int?
    var canGoBack = false
    var canGoForward = false
    let turn: (Int) -> Void
    var showPanel: (() -> Void)? = nil
    /// Set for a tab: the note being played is coloured by its clock.
    var reading: TabReading?

    func makeUIView(context: Context) -> SheetScrollView {
        SheetScrollView()
    }

    func updateUIView(_ view: SheetScrollView, context: Context) {
        view.show(self)
    }

    /// SwiftUI may keep the removed view alive briefly; drop the PDF and its bitmaps now.
    static func dismantleUIView(_ view: SheetScrollView, coordinator: Void) {
        view.discardSheet()
    }
}

final class SheetScrollView: UIScrollView, UIScrollViewDelegate {
    private let paper: PaperView
    private var fittedSize = CGSize.zero
    private var link: CADisplayLink?

    init(renderer: SheetRenderer = SheetRenderer()) {
        paper = PaperView(renderer: renderer)
        super.init(frame: .zero)
        backgroundColor = .white
        contentInsetAdjustmentBehavior = .never
        allowsKeyboardScrolling = false
        delegate = self
        maximumZoomScale = 4
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        addSubview(paper)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped))
            swipe.direction = direction
            addGestureRecognizer(swipe)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// Drops the PDF, closures, renderer (and with it the cache and document) and backing bitmap; keeps zoom and layout.
    func discardSheet() {
        stop()
        paper.sheet = nil
        paper.updateMarks()
        paper.content = nil
        paper.accessibilityLabel = nil
        paper.accessibilityCustomActions = nil
        paper.updateMarker()
        paper.renderer = nil
        paper.layer.contents = nil
    }

    func show(_ sheet: SheetView) {
        let previous = paper.sheet
        let content = SheetRenderer.Content(sheet.page)
        let changed = paper.content != content
            || previous?.page.id != sheet.page.id
            || previous?.document !== sheet.document
        paper.sheet = sheet
        paper.content = content
        paper.accessibilityLabel = localized("Score, %1$@", sheet.page.label)
        if previous?.canGoBack != sheet.canGoBack || previous?.canGoForward != sheet.canGoForward {
            var actions: [UIAccessibilityCustomAction] = []
            if sheet.canGoBack { actions.append(turnAction(.previous)) }
            if sheet.canGoForward { actions.append(turnAction(.next)) }
            paper.accessibilityCustomActions = actions
        }
        if paper.night != sheet.night {
            paper.night = sheet.night
            backgroundColor = sheet.night ? PaperTone.nightPaper : .white
            paper.backgroundColor = backgroundColor
            paper.setNeedsDisplay()
        }
        if changed {
            fitPaper()
        } else if previous?.highlightedVisit != sheet.highlightedVisit || previous?.page.visibleStart != sheet.page.visibleStart {
            paper.updateMarker()
        }
        if let reading = sheet.reading, reading.rest == nil { run() } else { stop() }
        paper.updateMarks()
    }

    var isRunning: Bool { link != nil }

    /// The display link keeps its target. Let go of the view when SwiftUI does.
    private final class Pulse {
        weak var view: SheetScrollView?
        init(_ view: SheetScrollView) { self.view = view }
        @MainActor @objc func beat(_ link: CADisplayLink) {
            guard let view else { link.invalidate(); return }
            view.paper.updateMarks(at: link.timestamp)
        }
    }

    private func run() {
        guard link == nil, window != nil else { return }
        let link = CADisplayLink(target: Pulse(self), selector: #selector(Pulse.beat))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func stop() {
        link?.invalidate()
        link = nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stop() } else if let reading = paper.sheet?.reading, reading.rest == nil { run() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if fittedSize != bounds.size { fitPaper() }
    }

    private func fitPaper() {
        fittedSize = bounds.size
        zoomScale = 1
        paper.contentScaleFactor = traitCollection.displayScale
        contentOffset = .zero
        var canvas = fittedSize
        if let page = paper.sheet?.page, page.isOversized {
            canvas.height = max(canvas.height, page.canvasHeight(for: canvas.width))
        }
        paper.frame = CGRect(origin: .zero, size: canvas)
        paper.updateMarker()
        paper.updateMarks()
        contentSize = canvas
        paper.setNeedsDisplay()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { paper }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        let limit = 4096 / max(1, max(paper.bounds.width, paper.bounds.height))
        paper.contentScaleFactor = min(limit, traitCollection.displayScale * scale)
        paper.setNeedsDisplay()
    }

    private func turnAction(_ direction: TurnAction) -> UIAccessibilityCustomAction {
        UIAccessibilityCustomAction(name: direction.title) { [weak self] action in
            guard let self, zoomScale == 1, let sheet = paper.sheet, let step = direction.step,
                  paper.accessibilityCustomActions?.contains(where: { $0 === action }) == true else { return false }
            sheet.turn(step)
            return true
        }
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        let fraction = (tap.location(in: self).x - bounds.minX) / max(bounds.width, 1)
        if (0.30...0.70).contains(fraction), let show = paper.sheet?.showPanel {
            show()
            return
        }
        guard zoomScale == 1 else { return }
        paper.sheet?.turn(fraction < 0.5 ? -1 : 1)
    }

    @objc private func swiped(_ swipe: UISwipeGestureRecognizer) {
        guard zoomScale == 1 else { return }
        paper.sheet?.turn(swipe.direction == .left ? 1 : -1)
    }
}

private final class PaperView: UIView {
    var sheet: SheetView?
    var content: SheetRenderer.Content?
    var renderer: SheetRenderer?
    var night = false
    private let marker = UIView()
    private let marks = TabMarks()
    private var steady = SteadyClock()
    private var lastFrame: CFTimeInterval?

    init(renderer: SheetRenderer) {
        self.renderer = renderer
        super.init(frame: .zero)
        backgroundColor = .white
        contentMode = .redraw
        isAccessibilityElement = true
        accessibilityTraits = .image
        accessibilityIdentifier = "paper"
        marker.accessibilityIdentifier = "readingLine"
        marker.isUserInteractionEnabled = false
        marker.backgroundColor = UIColor(Color.segnoGold)
        marker.layer.cornerRadius = 1.5
        marker.isHidden = true
        addSubview(marker)
        addSubview(marks)
    }

    func updateMarks(at time: CFTimeInterval = CACurrentMediaTime()) {
        guard let page = sheet?.page, let tab = page.tab, let reading = sheet?.reading else { marks.clear(); lastFrame = nil; return }
        marks.frame = bounds
        if let rest = reading.rest {
            steady.rest(at: rest)
            lastFrame = nil
        } else {
            steady.advance(to: reading.session.liveSeconds, after: max(0, time - (lastFrame ?? time)), rate: reading.session.rate)
            lastFrame = time
        }
        // A recording may start before the music does.
        guard steady.time >= reading.clock.starts[0] else { marks.clear(); return }
        let place = reading.clock.place(at: steady.time)
        marks.show(tab, fraction: page.widthFraction, visit: place.visit, part: place.part, night: night)
    }

    /// Move a small view at row boundaries without changing zoom or rerasterizing the PDF.
    func updateMarker() {
        marker.isHidden = true
        accessibilityValue = nil
        guard let sheet, let visit = sheet.highlightedVisit, let content else { return }
        let frames = content.rowFrames(in: bounds.size)
        let index = visit - sheet.page.visibleStart
        guard frames.indices.contains(index) else { return }
        let row = frames[index]
        marker.frame = CGRect(x: max(0, row.minX - 6), y: row.minY, width: 3, height: row.height)
        marker.isHidden = false
        let bar = sheet.page.tab?.sheet.paper.number(of: visit)
        accessibilityValue = bar.map { localized("Current bar %1$@", $0) } ?? localized("Current line %1$@", visit + 1)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func draw(_ rect: CGRect) {
        guard let sheet, let content, let renderer,
              let image = renderer.image(document: sheet.document, content: content,
                                         size: bounds.size, scale: contentScaleFactor) else { return }
        PaperTone.draw(image, in: bounds, night: night)
    }
}
