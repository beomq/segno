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

/// What turned and flowing paper share: taps at the edges, swipes and the same turns for VoiceOver.
class PaperScrollView: UIScrollView {
    var turn: ((Int) -> Void)?
    var showPanel: (() -> Void)?
    /// The element VoiceOver reads as the score.
    var spokenPaper: UIView { self }

    init() {
        super.init(frame: .zero)
        backgroundColor = .white
        contentInsetAdjustmentBehavior = .never
        allowsKeyboardScrolling = false
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped))
            swipe.direction = direction
            addGestureRecognizer(swipe)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func offerTurns(back: Bool, forward: Bool) {
        let offered = [back ? TurnAction.previous.title : nil, forward ? TurnAction.next.title : nil].compactMap { $0 }
        guard spokenPaper.accessibilityCustomActions?.map(\.name) != offered else { return }
        spokenPaper.accessibilityCustomActions = (back ? [turnAction(.previous)] : []) + (forward ? [turnAction(.next)] : [])
    }

    private func turnAction(_ direction: TurnAction) -> UIAccessibilityCustomAction {
        UIAccessibilityCustomAction(name: direction.title) { [weak self] action in
            guard let self, zoomScale == 1, let turn, let step = direction.step,
                  spokenPaper.accessibilityCustomActions?.contains(where: { $0 === action }) == true else { return false }
            turn(step)
            return true
        }
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        let fraction = (tap.location(in: self).x - bounds.minX) / max(bounds.width, 1)
        if (0.30...0.70).contains(fraction), let showPanel {
            showPanel()
            return
        }
        guard zoomScale == 1 else { return }
        turn?(fraction < 0.5 ? -1 : 1)
    }

    @objc private func swiped(_ swipe: UISwipeGestureRecognizer) {
        guard zoomScale == 1 else { return }
        turn?(swipe.direction == .left ? 1 : -1)
    }
}

final class SheetScrollView: PaperScrollView, UIScrollViewDelegate {
    private let paper: PaperView
    private var fittedSize = CGSize.zero
    override var spokenPaper: UIView { paper }

    init(renderer: SheetRenderer = SheetRenderer()) {
        paper = PaperView(renderer: renderer)
        super.init()
        delegate = self
        maximumZoomScale = 4
        addSubview(paper)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// Drops the PDF, closures, renderer (and with it the cache and document) and backing bitmap; keeps zoom and layout.
    func discardSheet() {
        turn = nil
        showPanel = nil
        paper.sheet = nil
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
        turn = sheet.turn
        showPanel = sheet.showPanel
        paper.accessibilityLabel = localized("Score, %1$@", sheet.page.label)
        offerTurns(back: sheet.canGoBack, forward: sheet.canGoForward)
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
        contentSize = canvas
        paper.setNeedsDisplay()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { paper }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        let limit = 4096 / max(1, max(paper.bounds.width, paper.bounds.height))
        paper.contentScaleFactor = min(limit, traitCollection.displayScale * scale)
        paper.setNeedsDisplay()
    }

}

private final class PaperView: UIView {
    var sheet: SheetView?
    var content: SheetRenderer.Content?
    var renderer: SheetRenderer?
    var night = false
    private let marker = UIView()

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
        accessibilityValue = localized("Current line %1$@", visit + 1)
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
