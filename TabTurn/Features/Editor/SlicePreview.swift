import SwiftUI

struct SlicePreview: View {
    @MainActor final class Source {
        let document: CGPDFDocument
        private let renderer = SheetRenderer(byteLimit: 16 * 1024 * 1024)
        var pageCount: Int { document.numberOfPages }

        init?(url: URL) {
            guard let pdf = CGPDFDocument(url as CFURL), pdf.isUnlocked, pdf.numberOfPages > 0 else { return nil }
            document = pdf
        }

        func aspect(_ page: Int) -> Double {
            guard let size = document.page(at: page)?.visibleSize else { return 0 }
            return size.height / size.width
        }

        func image(_ slice: ScoreSlice) -> CGImage? {
            let ratio = slice.stack?.totalHeight ?? aspect(slice.page)
            guard ratio.isFinite && ratio > 0 else { return nil }
            let width = min(2048, 3072 / ratio, (3_500_000 / ratio).squareRoot())
            let content = slice.stack.map(SheetRenderer.Content.joined) ?? .slice(page: slice.page, top: 0, bottom: 1)
            return renderer.image(document: document, content: content,
                                  size: CGSize(width: width, height: width * ratio), scale: 1)
        }
    }

    let draft: ArrangementDraft
    let source: Source?
    let failed: Bool
    @Binding var target: ArrangementDraft.Boundary
    @GestureState private var dragging = false
    @State private var editingBoundary = false

    var body: some View {
        if let source, let slice = draft.selected, let image = source.image(slice) {
            Image(decorative: image, scale: 1)
                .resizable()
                .scaledToFit()
                .overlay { boundaries(slice) }
                .shadow(color: EditorStyle.shadow, radius: EditorStyle.shadowRadius)
                .padding(.horizontal, EditorStyle.Space.l)
                .padding(.vertical, EditorStyle.Space.s)
                .accessibilityElement(children: .ignore)
                .accessibilityIdentifier("editorPreview")
                .accessibilityLabel("\(slice.sourceLabel), \(target.title)")
                .accessibilityValue(draft.value(for: target).formatted(.percent.precision(.fractionLength(1))))
                .accessibilityAdjustableAction { direction in
                    let delta = direction == .increment ? ArrangementDraft.step : -ArrangementDraft.step
                    draft.set(target, to: draft.value(for: target) + delta)
                }
        } else if failed || source != nil {
            ContentUnavailableView(localized("Can’t open preview"), systemImage: "doc.badge.ellipsis")
        } else {
            ProgressView(localized("Opening score"))
        }
    }

    // Use the fitted image's coordinates, not the surrounding letterbox. Moving a
    // boundary changes the overlay only, never the pixels requested from the PDF.
    private func boundaries(_ slice: ScoreSlice) -> some View {
        GeometryReader { proxy in
            let height = proxy.size.height
            ZStack(alignment: .top) {
                if draft.usesRows, slice.stack == nil {
                    ForEach(draft.slices.filter { $0.page == slice.page && $0.stack == nil }) { row in
                        Rectangle().fill(EditorStyle.accent.opacity(0.72)).frame(height: 1)
                            .offset(y: height * row.top)
                    }
                }
                if let parts = slice.stack {
                    ForEach(1..<parts.count, id: \.self) { i in
                        let seam = parts.prefix(i).reduce(0.0) { $0 + $1.height } / parts.totalHeight
                        Rectangle().fill(EditorStyle.accent.opacity(0.65)).frame(height: 1)
                            .offset(y: height * seam)
                    }
                }
                EditorStyle.dim.frame(height: height * slice.top)
                EditorStyle.dim.frame(height: height * (1 - slice.bottom)).offset(y: height * slice.bottom)
                ForEach(ArrangementDraft.Boundary.allCases, id: \.self) { boundary in
                    if draft.range(for: boundary) != nil {
                        let y = height * draft.value(for: boundary)
                        let active = target == boundary
                        let tint = boundary == .cut ? EditorStyle.cut : EditorStyle.accent
                        Rectangle().fill(tint).frame(height: active ? 3 : 1).offset(y: y - 1)
                        if active {
                            Capsule().fill(tint)
                                .frame(width: EditorStyle.gripSize.width, height: EditorStyle.gripSize.height)
                                .overlay(Capsule().stroke(Color.white, lineWidth: 1))
                                .offset(y: y - EditorStyle.gripSize.height / 2)
                        }
                    }
                }
            }
            .frame(width: proxy.size.width, height: height, alignment: .top)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($dragging) { _, active, _ in active = true }
                .onChanged { event in
                    guard height > 0 else { return }
                    if !editingBoundary {
                        draft.beginHistoryGroup()
                        editingBoundary = true
                    }
                    draft.set(target, to: event.location.y / height)
                }
                .onEnded { _ in finishBoundaryEdit() })
            // A cancelled gesture can reset without delivering onEnded.
            .onChange(of: dragging) { if !dragging { finishBoundaryEdit() } }
            .onDisappear { finishBoundaryEdit() }
        }
    }

    private func finishBoundaryEdit() {
        guard editingBoundary else { return }
        editingBoundary = false
        draft.endHistoryGroup()
    }
}
