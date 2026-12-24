import CoreGraphics
import Foundation

/// Heights are expressed at a common width, after applying the PDF's rotation.
struct ScoreRegion: Codable, Hashable, Sendable {
    let page: Int
    var top: Double = 0
    var bottom: Double = 1
    let aspect: Double

    var height: Double { (bottom - top) * aspect }
}

extension CGPDFPage {
    var visibleSize: CGSize {
        let crop = getBoxRect(.cropBox).intersection(getBoxRect(.mediaBox))
        return rotationAngle % 180 == 0 ? crop.size : CGSize(width: crop.height, height: crop.width)
    }

    /// The visible page drawn `width` pixels wide in 8-bit gray, top row first.
    func gray(width: Int, maxHeight: Int) -> (pixels: [UInt8], height: Int)? {
        let size = visibleSize
        guard size.width > 0, size.height > 0, width > 0, maxHeight > 0 else { return nil }
        let height = Int(min(CGFloat(maxHeight), max(1, CGFloat(width) * size.height / size.width)))
        var pixels = [UInt8](repeating: 0, count: width * height)
        let rendered = pixels.withUnsafeMutableBytes { buffer -> Bool in
            // The context is released before the array's scoped mutable storage ends.
            guard let bitmap = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                         bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
            bitmap.setFillColor(gray: 1, alpha: 1)
            bitmap.fill(CGRect(x: 0, y: 0, width: width, height: height))
            bitmap.scaleBy(x: CGFloat(width) / size.width, y: CGFloat(height) / size.height)
            bitmap.concatenate(getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size),
                                                   rotate: 0, preserveAspectRatio: true))
            bitmap.drawPDFPage(self)
            return true
        }
        // The bitmap's memory starts with the top row of the page.
        return rendered ? (pixels, height) : nil
    }
}

/// One screen. The optional stack keeps old single-page records decodable.
/// Top and bottom always refer to the entire untrimmed editing canvas.
struct ScoreSlice: Identifiable, Codable, Hashable, Sendable {
    private(set) var id: UUID
    let page: Int
    var top: Double { didSet { if oldValue != top { estimatedMeasures = nil } } }
    var bottom: Double { didSet { if oldValue != bottom { estimatedMeasures = nil } } }
    private(set) var stack: [ScoreRegion]?
    /// True when the player has nothing to play in this row. Optional so older records decode.
    var rests: Bool?
    /// A scan hint for this crop only. Splits, joins and boundary changes invalidate it.
    var estimatedMeasures: Int?

    init(id: UUID = UUID(), page: Int, top: Double = 0, bottom: Double = 1) {
        self.id = id
        self.page = page
        self.top = top
        self.bottom = bottom
    }

    private init(id: UUID, regions: [ScoreRegion]) {
        let first = regions[0]
        if regions.count == 1 {
            self.init(id: id, page: first.page, top: first.top, bottom: first.bottom)
        } else {
            self.init(id: id, page: first.page)
            stack = regions
        }
    }

    /// Equivalent crops from independently imported files have unrelated UUIDs.
    func sameRegion(as other: Self) -> Bool {
        page == other.page && top == other.top && bottom == other.bottom && stack == other.stack
    }

    func isValid(pageCount: Int) -> Bool {
        guard (1...pageCount).contains(page), top >= 0, top < bottom, bottom <= 1 else { return false }
        guard let stack else { return true }
        return stack.count >= 2 && stack.first?.page == page && stack.allSatisfy {
            (1...pageCount).contains($0.page) && $0.top >= 0 && $0.top < $0.bottom && $0.bottom <= 1
                && $0.height.isFinite && $0.height > 0
        } && stack.totalHeight.isFinite
    }

    var regions: [ScoreRegion] {
        guard let stack else { return [ScoreRegion(page: page, top: top, bottom: bottom, aspect: 1)] }
        if top == 0 && bottom == 1 { return stack }
        let height = stack.totalHeight
        var cursor = 0.0
        return stack.compactMap { region in
            let start = cursor
            cursor += region.height
            guard bottom > start / height, top < cursor / height else { return nil }
            var visible = region
            if top > start / height { visible.top = region.top + (top * height - start) / region.aspect }
            if bottom < cursor / height { visible.bottom = region.top + (bottom * height - start) / region.aspect }
            return visible.top < visible.bottom ? visible : nil
        }
    }

    var sourceLabel: String {
        let parts = regions
        guard let first = parts.first, let last = parts.last else { return localized("Empty section") }
        if first.page == last.page && parts.count == 1 { return localized("PDF page %1$@", first.page) }
        if parts.count == 2 { return localized("PDF pages %1$@ + %2$@", first.page, last.page) }
        return localized("PDF page %1$@ and %2$@ more", first.page, parts.count - 1)
    }

    func joined(with following: ScoreSlice, aspect: (Int) -> Double) -> ScoreSlice {
        var result = [ScoreRegion]()
        for part in regions + following.regions {
            if let last = result.last, last.page == part.page, last.bottom == part.top {
                result[result.count - 1].bottom = part.bottom
            } else {
                result.append(ScoreRegion(page: part.page, top: part.top, bottom: part.bottom, aspect: aspect(part.page)))
            }
        }
        return ScoreSlice(id: id, regions: result)
    }

    func subrange(_ range: Range<Double>, id: UUID = UUID()) -> ScoreSlice {
        var section = self
        section.top = range.lowerBound
        section.bottom = range.upperBound
        var part = ScoreSlice(id: id, regions: section.regions)
        part.rests = rests
        return part
    }

    func duplicate() -> ScoreSlice {
        var copy = self
        copy.id = UUID()
        return copy
    }
}

extension Array where Element == ScoreRegion {
    var totalHeight: Double { reduce(0) { $0 + $1.height } }
}
