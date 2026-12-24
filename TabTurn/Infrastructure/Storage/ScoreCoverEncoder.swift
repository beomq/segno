import ImageIO
import CoreGraphics
import Foundation
import UniformTypeIdentifiers

enum ScoreCover {
    static let side = 480

    /// A square from the top of page one: the title and the first systems.
    static func jpeg(of document: CGPDFDocument) -> Data? {
        guard let page = document.page(at: 1) else { return nil }
        let visible = page.visibleSize
        guard visible.width > 0, visible.height > 0,
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let edge = CGFloat(side)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: edge, height: edge))
        let scale = edge / visible.width
        let height = visible.height * scale
        // Bitmap rows run upward: pin the page's top edge to the top, or centre a page shorter than the square.
        context.translateBy(x: 0, y: height > edge ? edge - height : (edge - height) / 2)
        context.scaleBy(x: scale, y: scale)
        // Content outside the crop box must not show in the margins of a short page.
        context.clip(to: CGRect(origin: .zero, size: visible))
        context.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: visible),
                                                     rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(page)
        let data = NSMutableData()
        guard let image = context.makeImage(),
              let file = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(file, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(file) ? data as Data : nil
    }
}
