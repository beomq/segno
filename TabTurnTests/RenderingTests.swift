import XCTest
import SwiftUI
import UIKit
@testable import TabTurn

final class RenderingTests: XCTestCase {
    @MainActor func testCurrentLineMarkerUsesActualGeometryAndKeepsZoomWhenOnlyTheLineChanges() throws {
        let pdf = try XCTUnwrap(Song.horizon.document)
        let size = CGSize(width: 420, height: 520)
        let pages = ReadingLayout.responsive(song: .horizon, rows: [], size: size,
                                             options: LayoutOptions(percent: 80, rowLimit: 3, overlap: 1),
                                             position: 0).pages
        let page = pages[1]
        XCTAssertEqual(page.visibleStart, 2)
        let content = SheetRenderer.Content(page)
        let frames = content.rowFrames(in: size)
        XCTAssertEqual(frames.count, 3)
        XCTAssertEqual(frames[0].height, 336 * 109 / 976, accuracy: 0.001)
        XCTAssertEqual(frames[2].height, 336 * 273 / 976, accuracy: 0.001)
        let scroll = SheetScrollView()
        scroll.frame = CGRect(origin: .zero, size: size)
        func show(_ visit: Int?) {
            scroll.show(SheetView(document: pdf, page: page, highlightedVisit: visit, turn: { _ in }))
        }
        show(2)
        let paper = try XCTUnwrap(scroll.viewForZooming(in: scroll))
        let marker = try XCTUnwrap(paper.subviews.first { $0.accessibilityIdentifier == "readingLine" })
        XCTAssertFalse(marker.isUserInteractionEnabled)
        XCTAssertEqual(marker.frame.midY, frames[0].midY, accuracy: 0.01)
        XCTAssertLessThanOrEqual(marker.frame.maxX, frames[0].minX)
        scroll.setZoomScale(2, animated: false)
        show(4)
        XCTAssertEqual(scroll.zoomScale, 2)
        XCTAssertEqual(marker.frame.midY, frames[2].midY, accuracy: 0.01)
        XCTAssertEqual(paper.accessibilityValue, "현재 5번째 줄")
        show(1)
        XCTAssertTrue(marker.isHidden)
        XCTAssertNil(paper.accessibilityValue)
        show(3)
        XCTAssertFalse(marker.isHidden)
        show(nil)
        XCTAssertTrue(marker.isHidden)
    }

    @MainActor func testFirstAndLastPageUseIdenticalMusicScaleAndTopInset() throws {
        let pdf = try XCTUnwrap(Song.horizon.document)
        let size = CGSize(width: 812, height: 310)
        let manual = ReadingLayout(song: .horizon, size: size, position: 0, overlap: 1)
        let automatic = TurnPlan(map: BeatMap(song: .horizon), size: size, options: TurnOptions(song: .horizon))
        for layout in [manual, automatic.layout(at: 0)] {
            var scales = [CGFloat]()
            var starts = [CGFloat]()
            var firstLine = false
            let renderer = SheetRenderer { context, _ in
                scales.append(context.ctm.a)
                if firstLine {
                    starts.append(context.boundingBoxOfClipPath.applying(context.ctm).maxY)
                    firstLine = false
                }
            }
            for page in layout.pages {
                firstLine = true
                _ = try XCTUnwrap(renderer.image(document: pdf, content: .init(page), size: size, scale: 1))
            }
            let reference = try XCTUnwrap(scales.first)
            for scale in scales { XCTAssertEqual(scale, reference, accuracy: 0.0001) }
            let inset = try XCTUnwrap(starts.first)
            for start in starts { XCTAssertEqual(start, inset, accuracy: 1) }
        }
    }

    @MainActor func testRepeatedRegionRendersOnceAndChangedCropRendersAgain() throws {
        let pdf = try XCTUnwrap(Song.horizon.document)
        var draws = 0
        let renderer = SheetRenderer { context, page in
            draws += 1
            context.drawPDFPage(page)
        }
        let size = CGSize(width: 400, height: 600)
        let region = SheetRenderer.Content(MusicPage(
            slice: ScoreSlice(page: 1, top: 0.1, bottom: 0.4), index: 0))
        let first = try XCTUnwrap(renderer.image(document: pdf, content: region, size: size, scale: 2))
        for _ in 0..<2 {
            let sameCrop = SheetRenderer.Content(MusicPage(
                slice: ScoreSlice(page: 1, top: 0.1, bottom: 0.4), index: 1))
            let repeated = try XCTUnwrap(renderer.image(document: pdf, content: sameCrop, size: size, scale: 2))
            XCTAssertTrue(first === repeated)
        }
        XCTAssertEqual(draws, 1, "Three requests must interpret the PDF only once")
        let changed = try XCTUnwrap(renderer.image(document: pdf,
                         content: .slice(page: 1, top: 0.4, bottom: 0.7), size: size, scale: 2))
        XCTAssertFalse(first === changed)
        XCTAssertNotEqual(first.dataProvider?.data as Data?, changed.dataProvider?.data as Data?)
        XCTAssertEqual(draws, 2)
        XCTAssertEqual(renderer.byteCount, first.bytesPerRow * first.height + changed.bytesPerRow * changed.height)
        print("PDF region: requests=4, actual PDF draws=\(draws), cached bytes=\(renderer.byteCount)")
    }

    @MainActor func testRepeatedStaffGeometryReusesBitmapAcrossPositions() throws {
        let pdf = try XCTUnwrap(Song.horizon.document)
        var draws = 0
        let renderer = SheetRenderer { context, page in
            draws += 1
            context.drawPDFPage(page)
        }
        let lines = Song.horizon.lines
        let original = SheetRenderer.Content(MusicPage(lines: lines[5...6]))
        let repeated = SheetRenderer.Content(MusicPage(lines: lines[11...12]))
        let size = CGSize(width: 700, height: 900)
        let first = try XCTUnwrap(renderer.image(document: pdf, content: original, size: size, scale: 1))
        let second = try XCTUnwrap(renderer.image(document: pdf, content: repeated, size: size, scale: 1))
        XCTAssertTrue(first === second)
        XCTAssertEqual(draws, 2, "Two staff systems are drawn once each, including their shared-edge cuts")
    }

    @MainActor func testCacheEvictsLeastRecentlyUsedRegionsWithinHardByteBudget() throws {
        let pdf = try XCTUnwrap(Song.horizon.document)
        var draws = 0
        let renderer = SheetRenderer { context, page in
            draws += 1
            context.drawPDFPage(page)
        }
        let size = CGSize(width: 1024, height: 1024)
        var imageBytes = 0
        for index in 0..<18 {
            let image = try XCTUnwrap(renderer.image(document: pdf,
                            content: .slice(page: 1, top: Double(index) / 32, bottom: Double(index + 1) / 32),
                            size: size, scale: 1))
            imageBytes = image.bytesPerRow * image.height
            XCTAssertLessThanOrEqual(renderer.byteCount, renderer.byteLimit)
        }
        XCTAssertEqual(draws, 18)
        XCTAssertEqual(renderer.byteCount, (renderer.byteLimit / imageBytes) * imageBytes)
        _ = renderer.image(document: pdf, content: .slice(page: 1, top: 17.0 / 32, bottom: 18.0 / 32),
                           size: size, scale: 1)
        XCTAssertEqual(draws, 18, "The most recent region is still cached")
        _ = renderer.image(document: pdf, content: .slice(page: 1, top: 0, bottom: 1.0 / 32),
                           size: size, scale: 1)
        XCTAssertEqual(draws, 19, "The oldest region must have been evicted")
        print("PDF budget: image bytes=\(imageBytes), actual PDF draws=\(draws), retained bytes=\(renderer.byteCount), limit=\(renderer.byteLimit)")
    }

    @MainActor func testMemoryWarningPurgesAndDocumentSizeAndScaleInvalidate() throws {
        let pdf = try XCTUnwrap(Song.horizon.document)
        let otherPDF = try XCTUnwrap(Song.start.document)
        var draws = 0
        let renderer = SheetRenderer { context, page in
            draws += 1
            context.drawPDFPage(page)
        }
        let region = SheetRenderer.Content.slice(page: 1, top: 0, bottom: 0.5)
        let size = CGSize(width: 300, height: 400)
        _ = renderer.image(document: pdf, content: region, size: size, scale: 1)
        _ = renderer.image(document: pdf, content: region, size: size, scale: 2)
        _ = renderer.image(document: pdf, content: region, size: CGSize(width: 400, height: 300), scale: 2)
        XCTAssertEqual(draws, 3)
        let changedFile = try XCTUnwrap(renderer.image(document: otherPDF, content: region, size: size, scale: 1))
        XCTAssertEqual(draws, 4)
        XCTAssertEqual(renderer.byteCount, changedFile.bytesPerRow * changedFile.height)
        NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        XCTAssertEqual(renderer.byteCount, 0)
        _ = renderer.image(document: otherPDF, content: region, size: size, scale: 1)
        XCTAssertEqual(draws, 5)
    }

    @MainActor func testDismantlingRetainedSheetViewReleasesPayloadAndRenderer() throws {
        let pdf = try XCTUnwrap(Song.horizon.document)
        weak var spy: NSObject?
        weak var weakRenderer: SheetRenderer?
        let view: SheetScrollView
        do {
            let payload = NSObject()
            spy = payload
            let renderer = SheetRenderer()
            weakRenderer = renderer
            view = SheetScrollView(renderer: renderer)
            let page = MusicPage(lines: Song.horizon.lines[5...6])
            view.frame = CGRect(x: 0, y: 0, width: 400, height: 600)
            view.show(SheetView(document: pdf, page: page, turn: { _ in _ = payload }))
            _ = try XCTUnwrap(renderer.image(document: pdf, content: .init(page),
                                             size: CGSize(width: 400, height: 600), scale: 1))
            XCTAssertGreaterThan(renderer.byteCount, 0)
        }
        XCTAssertNotNil(spy, "The live view owns the sheet payload")
        XCTAssertNotNil(weakRenderer, "The live view owns the renderer")
        SheetView.dismantleUIView(view, coordinator: ())
        XCTAssertNil(spy, "A retained view must not keep the old payload")
        XCTAssertNil(weakRenderer, "A retained view must not keep the renderer, cache or document")
        withExtendedLifetime(view) {}
    }

    @MainActor func testSliceUsesRotatedVisibleCropBoxAndCentersItsAspectFit() throws {
        for rotation in [0, 90, 180, 270] {
            let pdf = try croppedPDF(rotation: rotation)
            let renderer = SheetRenderer()
            let size = CGSize(width: 300, height: 400)
            for (top, bottom, red) in [(0.0, 0.5, rotation < 180), (0.5, 1.0, rotation >= 180)] {
                let image = try XCTUnwrap(renderer.image(document: pdf,
                            content: .slice(page: 1, top: top, bottom: bottom), size: size, scale: 1))
                let bytes = try XCTUnwrap(image.dataProvider?.data) as Data
                // The renderer owns explicit RGBA pixels; both axes are sampled at center.
                let center = 200 * image.bytesPerRow + 150 * 4
                XCTAssertEqual(bytes[center], red ? 255 : 0, "rotation=\(rotation), top=\(top)")
                XCTAssertEqual(bytes[center + 2], red ? 0 : 255, "rotation=\(rotation), top=\(top)")
                let margin = 150 * 4
                XCTAssertEqual(Array(bytes[margin..<(margin + 4)]), [255, 255, 255, 255])
            }
        }
    }

    func testCoverStartsAtTheTopOfTheVisiblePageAndCentresAShortOne() throws {
        // Tall pages (0, 180) fill the square from their top edge; wide ones (90, 270) sit between white margins.
        let expected: [Int: [(row: Int, red: Bool?)]] = [
            0: [(100, true), (430, false)], 180: [(100, false), (430, true)],
            90: [(40, nil), (160, true), (320, false), (440, nil)],
            270: [(40, nil), (160, false), (320, true), (440, nil)]
        ]
        for (rotation, samples) in expected {
            let data = try XCTUnwrap(ScoreCover.jpeg(of: try croppedPDF(rotation: rotation)))
            let cover = try XCTUnwrap(UIImage(data: data)?.cgImage)
            let pixels = try rgba(cover)
            for sample in samples {
                let at = (sample.row * cover.width + cover.width / 2) * 4
                let (red, blue) = (pixels[at], pixels[at + 2])
                switch sample.red {
                case true?: XCTAssertTrue(red > 200 && blue < 60, "rotation=\(rotation), row=\(sample.row)")
                case false?: XCTAssertTrue(red < 60 && blue > 200, "rotation=\(rotation), row=\(sample.row)")
                case nil: XCTAssertTrue(red > 240 && blue > 240, "rotation=\(rotation), row=\(sample.row)")
                }
            }
        }
    }

    @MainActor func testNightPaperTurnsPaperDarkAndInkLightWithoutChangingDayPaper() throws {
        let bounds = CGRect(x: 0, y: 0, width: 40, height: 40)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
        let page = try XCTUnwrap(renderer.image { context in
            UIColor.white.setFill()
            context.fill(bounds)
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 20, height: 40))
        }.cgImage)
        for night in [false, true] {
            let drawn = try XCTUnwrap(renderer.image { _ in PaperTone.draw(page, in: bounds, night: night) }.cgImage)
            let pixels = try rgba(drawn)
            let ink = Int(pixels[(20 * 40 + 10) * 4])
            let paper = Int(pixels[(20 * 40 + 30) * 4])
            if night {
                XCTAssertGreaterThan(ink, 200)
                XCTAssertLessThan(paper, 40)
            } else {
                XCTAssertEqual([ink, paper], [0, 255])
            }
        }
    }

    /// RGBA bytes of an image, top row first.
    private func rgba(_ image: CGImage) throws -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                                                  bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                                  space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return pixels
    }

    /// A real PDF with nonzero crop origin, /Rotate, and independently known colors.
    private func croppedPDF(rotation: Int) throws -> CGPDFDocument {
        let bands = rotation % 180 == 0
            ? "1 0 0 rg 50 250 200 150 re f 0 0 1 rg 50 100 200 150 re f"
            : "1 0 0 rg 50 100 100 300 re f 0 0 1 rg 150 100 100 300 re f"
        let stream = "0 1 0 rg 0 0 300 500 re f \(bands)\n"
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 500] /CropBox [50 100 250 400] /Rotate \(rotation) /Resources << >> /Contents 4 0 R >>",
            "<< /Length \(stream.utf8.count) >>\nstream\n\(stream)endstream"
        ]
        var data = Data("%PDF-1.4\n".utf8)
        var offsets = [0]
        for (index, object) in objects.enumerated() {
            offsets.append(data.count)
            data.append(Data("\(index + 1) 0 obj\n\(object)\nendobj\n".utf8))
        }
        let xref = data.count
        data.append(Data("xref\n0 5\n0000000000 65535 f \n".utf8))
        for offset in offsets.dropFirst() {
            data.append(Data(String(format: "%010d 00000 n \n", offset).utf8))
        }
        data.append(Data("trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n".utf8))
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        return try XCTUnwrap(CGPDFDocument(provider))
    }
}
