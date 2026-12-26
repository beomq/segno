import CoreGraphics
import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// On-demand paper bitmaps. All PDF access stays on the UI actor.
@MainActor
final class SheetRenderer: NSObject {
    enum Content: Hashable {
        struct System: Hashable {
            let page: Int
            let top: CGFloat
            let bottom: CGFloat
            let edge: [CGFloat]

            var sharedEdge: CGRect? {
                guard edge.count == 4 else { return nil }
                return CGRect(x: edge[0], y: edge[1], width: edge[2], height: edge[3])
            }

            init(_ line: Staff) {
                page = line.sourcePage
                top = line.y.lowerBound
                bottom = line.y.upperBound
                edge = line.sharedEdge.map { [$0.minX, $0.minY, $0.width, $0.height] } ?? []
            }
        }

        enum Row: Hashable {
            case system(System)
            case regions([ScoreRegion])

            /// Height per unit of music width.
            var height: CGFloat {
                switch self {
                case .system(let line): (line.bottom - line.top) / 976
                case .regions(let parts): CGFloat(parts.totalHeight)
                }
            }
        }

        case systems([System], height: CGFloat)
        case slice(page: Int, top: Double, bottom: Double)
        case joined([ScoreRegion])
        case fitted([ScoreRegion], height: CGFloat)
        /// Responsive rows at `fraction` of the paper width, `gap` 976-wide units apart.
        case rows([Row], gap: CGFloat, fraction: CGFloat)
        case tab(TabPage, fraction: CGFloat)

        init(_ page: MusicPage) {
            if let tab = page.tab {
                self = .tab(tab, fraction: page.widthFraction)
            } else if let gap = page.rowGap {
                let rows = page.slice == nil
                    ? page.lines.map { Row.system(System($0)) }
                    : page.sections.map(Row.regions)
                self = .rows(rows, gap: gap, fraction: page.widthFraction)
            } else if let slice = page.slice {
                if !page.regions.isEmpty { self = .fitted(page.regions, height: page.paperHeight) }
                else if slice.stack != nil { self = .joined(slice.regions) }
                else { self = .slice(page: slice.page, top: slice.top, bottom: slice.bottom) }
            } else {
                self = .systems(page.lines.map(System.init), height: page.paperHeight)
            }
        }

        /// The live reading marker and the cached PDF must agree on where each row sits.
        func rowFrames(in size: CGSize) -> [CGRect] {
            if case let .tab(page, fraction) = self { return page.frames(in: size, fraction: fraction) }
            guard case let .rows(rows, gap, fraction) = self, size.width > 0, size.height > 0 else { return [] }
            let unit = rows.reduce(gap / 976 * CGFloat(rows.count + 1)) { $0 + $1.height }
            guard unit > 0 else { return [] }
            let width = min(size.width * fraction, size.height / unit)
            let spacing = gap * width / 976
            var top = spacing
            return rows.map { row in
                let frame = CGRect(x: (size.width - width) / 2, y: top, width: width, height: row.height * width)
                top = frame.maxY + spacing
                return frame
            }
        }
    }

    private struct Key: Hashable {
        let document: ObjectIdentifier
        let content: Content
        let width: CGFloat
        let height: CGFloat
        let scale: CGFloat
    }

    private struct Entry {
        let image: CGImage
        var access: Int
        var bytes: Int { image.bytesPerRow * image.height }
    }

    // A strict retained-bitmap budget, rather than NSCache's advisory cost limit.
    let byteLimit: Int
    private(set) var byteCount = 0
    private var entries: [Key: Entry] = [:]
    private var clock = 0
    private var document: CGPDFDocument?
    private let drawPage: (CGContext, CGPDFPage) -> Void

    init(byteLimit: Int = 64 * 1024 * 1024,
         drawPage: @escaping (CGContext, CGPDFPage) -> Void = { $0.drawPDFPage($1) }) {
        self.byteLimit = byteLimit
        self.drawPage = drawPage
        super.init()
        #if canImport(UIKit)
        NotificationCenter.default.addObserver(self, selector: #selector(purge),
                                              name: UIApplication.didReceiveMemoryWarningNotification,
                                              object: nil)
        #endif
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc func purge() {
        entries.removeAll()
        byteCount = 0
    }

    func image(document: CGPDFDocument, content: Content, size: CGSize, scale: CGFloat) -> CGImage? {
        guard size.width.isFinite, size.height.isFinite, scale.isFinite,
              size.width > 0, size.height > 0, scale > 0 else { return nil }
        // Retaining the current document also prevents pointer-identity reuse.
        if self.document !== document {
            purge()
            self.document = document
        }
        let key = Key(document: ObjectIdentifier(document), content: content,
                      width: size.width, height: size.height, scale: scale)
        clock += 1
        if var entry = entries[key] {
            entry.access = clock
            entries[key] = entry
            return entry.image
        }

        let rasterScale = min(scale, 4096 / max(size.width, size.height))
        let width = max(1, Int(ceil(size.width * rasterScale)))
        let height = max(1, Int(ceil(size.height * rasterScale)))
        let bytes = width * 4 * height
        evict(toFit: bytes)
        guard let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: CGFloat(width) / size.width, y: -CGFloat(height) / size.height)
        let bounds = CGRect(origin: .zero, size: size)
        switch content {
        case .systems(let systems, let height):
            let width = height > 0 ? min(size.width, size.height / height) : size.width
            let frame = CGRect(x: bounds.midX - width / 2, y: 0, width: width, height: size.height)
            draw(systems: systems, document: document, bounds: frame, context: context)
        case let .slice(page, top, bottom):
            drawSlice(page: page, top: top, bottom: bottom, document: document,
                      bounds: bounds, context: context)
        case .joined(let regions), .fitted(let regions, _):
            let height: CGFloat
            if case .fitted(_, let common) = content { height = common } else { height = regions.totalHeight }
            let width = min(bounds.width, bounds.height / height)
            var y: CGFloat = 0
            for part in regions {
                let slot = CGRect(x: bounds.midX - width / 2, y: y, width: width, height: width * part.height)
                drawSlice(page: part.page, top: part.top, bottom: part.bottom, document: document,
                          bounds: slot, context: context)
                y = slot.maxY
            }
        case let .tab(page, fraction):
            page.draw(in: context, size: size, fraction: fraction)
        case let .rows(rows, _, _):
            for (row, frame) in zip(rows, content.rowFrames(in: size)) {
                switch row {
                case .system(let line):
                    draw(line, top: frame.minY, centerX: frame.midX, scale: frame.width / 976, document: document, context: context)
                case .regions(let parts):
                    var top = frame.minY
                    for part in parts {
                        let slot = CGRect(x: frame.minX, y: top, width: frame.width, height: frame.width * part.height)
                        drawSlice(page: part.page, top: part.top, bottom: part.bottom, document: document,
                                  bounds: slot, context: context)
                        top = slot.maxY
                    }
                }
            }
        }
        guard let image = context.makeImage() else { return nil }
        let cost = image.bytesPerRow * image.height
        if cost <= byteLimit {
            evict(toFit: cost)
            entries[key] = Entry(image: image, access: clock)
            byteCount += cost
        }
        return image
    }

    private func evict(toFit bytes: Int) {
        while byteCount + bytes > byteLimit,
              let oldest = entries.min(by: { $0.value.access < $1.value.access }) {
            byteCount -= oldest.value.bytes
            entries.removeValue(forKey: oldest.key)
        }
    }

    private func drawSlice(page: Int, top: Double, bottom: Double, document: CGPDFDocument,
                           bounds: CGRect, context: CGContext) {
        guard let source = document.page(at: page), top >= 0, bottom <= 1, top < bottom else { return }
        let visible = source.visibleSize
        guard visible.width > 0, visible.height > 0 else { return }
        let regionHeight = visible.height * CGFloat(bottom - top)
        let scale = min(bounds.width / visible.width, bounds.height / regionHeight)
        let region = CGRect(x: bounds.midX - visible.width * scale / 2,
                            y: bounds.midY - regionHeight * scale / 2,
                            width: visible.width * scale, height: regionHeight * scale)
        context.saveGState()
        context.clip(to: region)
        context.translateBy(x: region.minX, y: region.minY - visible.height * CGFloat(top) * scale)
        context.scaleBy(x: scale, y: scale)
        // getDrawingTransform accounts for /Rotate and nonzero crop-box origins.
        context.translateBy(x: 0, y: visible.height)
        context.scaleBy(x: 1, y: -1)
        context.concatenate(source.getDrawingTransform(.cropBox,
                            rect: CGRect(origin: .zero, size: visible),
                            rotate: 0, preserveAspectRatio: true))
        drawPage(context, source)
        context.restoreGState()
    }

    private func draw(systems: [Content.System], document: CGPDFDocument,
                      bounds: CGRect, context: CGContext) {
        // Preserve the original staff spacing and complementary beam cuts exactly.
        let height = systems.reduce(CGFloat.zero) { $0 + $1.bottom - $1.top }
        let spaces = CGFloat(systems.count + 1)
        let scale = min(bounds.width / 976, bounds.height / (height + spaces * 16))
        let gap = 16 * scale
        var top = gap
        for line in systems {
            guard draw(line, top: top, centerX: bounds.midX, scale: scale, document: document, context: context)
            else { return }
            top += (line.bottom - line.top) * scale + gap
        }
    }

    @discardableResult
    private func draw(_ line: Content.System, top: CGFloat, centerX: CGFloat, scale: CGFloat,
                      document: CGPDFDocument, context: CGContext) -> Bool {
        guard let source = document.page(at: line.page) else { return false }
        let box = source.getBoxRect(.mediaBox)
        let h = (line.bottom - line.top) * scale
        context.saveGState()
        context.translateBy(x: centerX - 500 * scale, y: top - line.top * scale)
            context.scaleBy(x: scale, y: scale)
            var region = CGRect(x: 0, y: line.top, width: 1000, height: h / scale)
            if let edge = line.sharedEdge {
                if edge.minY == region.minY {
                    context.addRect(edge)
                } else {
                    region.size.height -= edge.height
                    context.addRect(edge)
                }
            }
            context.addRect(region)
            context.clip(using: .evenOdd)
            context.scaleBy(x: 1000 / box.width, y: -1000 / box.width)
            context.translateBy(x: -box.minX, y: -box.maxY)
        drawPage(context, source)
        context.restoreGState()
        return true
    }
}
