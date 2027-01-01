import CoreGraphics
import UIKit
import XCTest
@testable import TabTurn

@MainActor
final class LibraryTests: XCTestCase {
    func testImportSeparatesMixedSystemsThroughTintWithoutSplittingLinkedTAB() async throws {
        // Alternating solo melody, joined string sets and a second part.
        // Low-contrast artwork spans several gaps, never just a single y coordinate.
        let systems = [[(57, 5), (106, 4)], [(176, 5)], [(257, 5)], [(340, 5), (402, 6)],
                       [(495, 5), (551, 4), (608, 4)]]
        for tint in [0.88, 0.78] {
            let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 540, height: 720)).pdfData { context in
                context.beginPage()
                let pen = context.cgContext
                pen.setFillColor(gray: CGFloat(tint), alpha: 1)
                for x in [108, 203, 313] {
                    pen.fill(CGRect(x: x, y: 122, width: 51, height: 393))
                }
                pen.setFillColor(gray: 0, alpha: 1)
                for group in systems {
                    let base = group[0].0
                    for (y, lines) in group {
                        for i in 0..<lines { pen.fill(CGRect(x: 28, y: y + 5 * i, width: 482, height: 1)) }
                        let bottom = y + 5 * (lines - 1) + 1
                        pen.fill(CGRect(x: 28, y: base, width: 1, height: bottom - base))
                        for x in [150, 270, 390, 509] { pen.fill(CGRect(x: x, y: y, width: 1, height: bottom - y)) }
                    }
                    // Chord text above the next system and lyrics below this one should not be lost.
                    for x in stride(from: 62, to: 486, by: 46) {
                        pen.fill(CGRect(x: x, y: base + 30, width: 15, height: 8))
                        pen.fill(CGRect(x: x, y: base - 16, width: 8, height: 8))
                    }
                }
            }
            let score = try await importFixture(data)
            let rows = try XCTUnwrap(score.rowSlices)
            XCTAssertEqual(rows.count, systems.count, "tint \(tint)")
            guard rows.count == systems.count else { continue }
            for (row, group) in zip(rows, systems) {
                let (last, n) = try XCTUnwrap(group.last)
                XCTAssertLessThanOrEqual(row.top * 720, Double(group[0].0 - 16))
                XCTAssertGreaterThanOrEqual(row.bottom * 720, Double(max(last + 5 * (n-1) + 1, group[0].0 + 38)))
            }
            XCTAssertEqual(rows.first?.top, 0)
            XCTAssertEqual(rows.last?.bottom, 1)
            for (a, b) in zip(rows, rows.dropFirst()) { XCTAssertEqual(a.bottom, b.top) }
            XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
            XCTAssertEqual(try Data(contentsOf: score.url), data)
        }
    }

    func testImportKeepsSixStringAndPianoPairsTogetherAndPreservesSeparateStaffs() async throws {
        // A short last page with thin, widely spaced joined staves. Crossing a
        // continuous barline would split the hands of a piano or the score and its TAB.
        for lowerLines in [5, 6] {
            let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 700)).pdfData { context in
                context.beginPage()
                let pen = context.cgContext
                pen.setFillColor(gray: 0.86, alpha: 1)
                pen.fill(CGRect(x: 184, y: 65, width: 123, height: 340))
                pen.setFillColor(gray: 0, alpha: 1)
                for y in [50, 270] {
                    for (top, count) in [(y, 5), (y + 92, lowerLines)] {
                        for line in 0..<count {
                            pen.fill(CGRect(x: 24, y: top + line * 6, width: 452, height: 1))
                        }
                    }
                    pen.fill(CGRect(x: 24, y: y, width: 1, height: 93 + 6 * (lowerLines - 1)))
                }
            }
            let score = try await importFixture(data)
            let rows = try XCTUnwrap(score.rowSlices)
            XCTAssertEqual(rows.count, 2)
            XCTAssertTrue((174...267).contains(try XCTUnwrap(rows.first).bottom * 700))
            XCTAssertEqual(rows.last?.bottom, 1)
        }
    }

    func testMixedNotationKeepsLyricsAndChordsWithTheirSystemAtTheEdgeOfAWatermark() async throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 480, height: 620)).pdfData { context in
            context.beginPage()
            let ink = context.cgContext
            // The narrow spaces either side of the gray area still look like
            // paper in the thumbnail. Cutting there would detach lyrics or chords.
            ink.setFillColor(gray: 0.87, alpha: 1)
            ink.fill(CGRect(x: 130, y: 132, width: 105, height: 279))
            ink.setFillColor(gray: 0, alpha: 1)
            for (top, rules) in [(60, 5), (112, 4), (201, 4), (295, 4), (423, 5), (472, 4)] {
                for i in 0..<rules {
                    ink.fill(CGRect(x: 25, y: top + 5 * i, width: 430, height: 1))
                }
            }
            for (top, height) in [(60, 68), (423, 65)] {
                ink.fill(CGRect(x: 25, y: top, width: 1, height: height))
            }
            for (a, b) in [(127, 201), (216, 295), (310, 423)] {
                for x in stride(from: 32, to: 431, by: 40) {
                    ink.fill(CGRect(x: x, y: a + 8, width: 10, height: 7))
                    ink.fill(CGRect(x: x, y: b - 15, width: 10, height: 7))
                }
            }
        }
        let score = try await importFixture(data)
        let rows = try XCTUnwrap(score.rowSlices)
        XCTAssertEqual(rows.count, 4)
        for (row, range) in zip(rows, [142.0...186.0, 231.0...280.0, 325.0...408.0]) {
            XCTAssertTrue(range.contains(row.bottom * 620), "Cut outside gap at \(row.bottom * 620)")
        }
    }

    func testImportDoesNotMakeASeparateTurnForCreditsBelowAHalfEmptyLastPage() async throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 480, height: 690)).pdfData { context in
            for watermark in [false, true] {
                context.beginPage()
                let ink = context.cgContext
                if watermark {
                    ink.setFillColor(gray: 0.85, alpha: 1)
                    ink.fill(CGRect(x: 80, y: 115, width: 140, height: 480))
                }
                ink.setFillColor(gray: 0, alpha: 1)
                for i in 0..<5 { ink.fill(CGRect(x: 25, y: 42 + 6 * i, width: 430, height: 1)) }
                ink.fill(CGRect(x: 452, y: 42, width: 3, height: 25))
                // Notes on ledger lines can extend below the staff.
                ink.fillEllipse(in: CGRect(x: 369, y: 118, width: 9, height: 6))
                ink.fill(CGRect(x: 376, y: 71, width: 1, height: 50))
                ink.stroke(CGRect(x: 25, y: 632, width: 430, height: 40))
                for y in [640, 651, 662] {
                    for x in stride(from: 34, to: 438, by: 27) {
                        ink.fill(CGRect(x: x, y: y, width: 19, height: 5))
                    }
                }
            }
        }
        let score = try await importFixture(data)
        let rows = try XCTUnwrap(score.rowSlices)
        XCTAssertEqual(rows.map(\.page), [1, 2])
        XCTAssertTrue(rows.allSatisfy { $0.top == 0 && $0.bottom == 1 })
        XCTAssertEqual(try Data(contentsOf: score.url), data)
    }

    func testSparseInkAndBroadGrayArtDoNotMergeIndependentLines() async throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 520, height: 760)).pdfData { context in
            for width in [100, 251] {
                context.beginPage()
                let ink = context.cgContext
                ink.setFillColor(gray: 0.777, alpha: 1)
                ink.fill(CGRect(x: 122, y: 30, width: width, height: 655))
                ink.setFillColor(gray: 0, alpha: 1)
                for top in [86, 232, 365, 508] {
                    for i in 0..<5 { ink.fill(CGRect(x: 28, y: top + i * 6, width: 465, height: 1)) }
                }
                // Slurs, stems or small fingerings leave no entirely white row.
                // These strokes do not connect the two staves at their left edges.
                for top in [86, 232, 365] {
                    for x in [57, 89, 143, 241, 356, 430] {
                        ink.fill(CGRect(x: x, y: top + 24, width: 1, height: 76))
                        ink.fill(CGRect(x: x + 17, y: top + 97, width: 1, height: 49))
                    }
                }
            }
        }
        let score = try await importFixture(data)
        let rows = try XCTUnwrap(score.rowSlices)
        for page in 1...2 {
            let actual = rows.filter { $0.page == page }
            XCTAssertEqual(actual.count, 4, "page \(page)")
            for (row, y) in zip(actual, [86.0, 232.0, 365.0, 508.0]) {
                XCTAssertLessThan(row.top * 760, y)
                XCTAssertGreaterThan(row.bottom * 760, y + 24)
            }
        }
    }

    func testLightPianoBarlinesJoinHandsButAPaleBlockAtTheLeftDoesNotJoinSystems() async throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 540, height: 722)).pdfData { context in
            context.beginPage()
            let ink = context.cgContext
            ink.setFillColor(gray: 0.75, alpha: 1)
            // A flat gray motif touches the left edge of both systems.
            ink.fill(CGRect(x: 12, y: 151, width: 130, height: 174))
            for base in [55, 319] {
                ink.setFillColor(gray: 0.74, alpha: 1)
                ink.fill(CGRect(x: 31, y: CGFloat(base), width: 1.2, height: 118))
                ink.setFillColor(gray: 0, alpha: 1)
                for y in [base, base + 93] {
                    for i in 0..<5 {
                        ink.fill(CGRect(x: 31, y: y + 6 * i, width: 472, height: 1))
                    }
                }
            }
        }
        let score = try await importFixture(data)
        let rows = try XCTUnwrap(score.rowSlices)
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue((174...319).contains(try XCTUnwrap(rows.first).bottom * 722))
        XCTAssertEqual(rows.last?.bottom, 1)
    }

    private func openingPDF(title: String, subtitle: String) -> Data {
        UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 704)).pdfData { context in
            context.beginPage()
            for (text, y, size) in [(title, 18, 28), (subtitle, 61, 13)] {
                let attributes = [NSAttributedString.Key.font: UIFont.boldSystemFont(ofSize: CGFloat(size))]
                let width = (text as NSString).size(withAttributes: attributes).width
                (text as NSString).draw(at: CGPoint(x: 250 - width / 2, y: CGFloat(y)), withAttributes: attributes)
            }
            ("4/4  BPM 120" as NSString).draw(at: CGPoint(x: 32, y: 112), withAttributes: [.font: UIFont.systemFont(ofSize: 11)])
            ("Intro   Am7" as NSString).draw(at: CGPoint(x: 32, y: 141), withAttributes: [.font: UIFont.systemFont(ofSize: 12)])
            for y in [166, 306, 446, 586] {
                for i in 0..<5 {
                    context.cgContext.fill(CGRect(x: 25, y: y + 6 * i, width: 450, height: 1))
                }
            }
        }
    }

    func testReadingHidesTitleAndArtistWithoutChangingVisitsOrFixedPages() async throws {
        let score = try await importFixture(openingPDF(title: "Evening Song", subtitle: "Kim Su"))
        let visits = try XCTUnwrap(score.rowSlices)
        XCTAssertEqual(visits.first?.top, 0)
        let book = Repertoire()
        book.open(score)
        book.display = ScoreDisplay()
        book.display.options.rowLimit = 1
        let pages = book.layout(for: CGSize(width: 700, height: 320)).pages
        let first = try XCTUnwrap(pages.first?.sections.first?.first)
        XCTAssertTrue((77...112).contains(first.top * 704), "reading starts at \(first.top * 704)")
        XCTAssertEqual(first.bottom, visits.first?.bottom)
        XCTAssertEqual(book.selection?.rowSlices, visits)
        XCTAssertEqual(book.importedPages.first?.regions.first?.top, 0)
        XCTAssertEqual(pages.count, visits.count)
        XCTAssertEqual(try XCTUnwrap(score.paper?.first?.opening).top, first.top)
    }

    func testExistingRowsHideTitleOnEveryVisitButKeepManualCrops() async throws {
        var score = try await importFixture(openingPDF(title: "Evening Song", subtitle: "Kim Su"))
        score.paper?[0].opening = nil
        let original = try XCTUnwrap(score.rowSlices?.first)
        var cropped = original.duplicate()
        cropped.top = 0.04
        let titleOnly = ScoreSlice(page: 1, bottom: 0.15)
        score.rowSlices = [original, cropped, original.duplicate(), titleOnly]
        let book = Repertoire()
        book.open(score)
        book.display = ScoreDisplay()
        book.display.options.rowLimit = 1
        let pages = book.layout(for: CGSize(width: 700, height: 320)).pages
        let tops = pages.compactMap { $0.sections.first?.first?.top }
        let first = try XCTUnwrap(tops.first)
        XCTAssertTrue((77...112).contains(first * 704))
        XCTAssertEqual(tops, [first, 0.04, first, 0])
        XCTAssertEqual(book.selection, score)
    }

    private func scannedOpening(title: String = "Evening Song", subtitle: String, pageNumber: Bool = false) throws -> Data {
        let data = openingPDF(title: title, subtitle: subtitle)
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let document = try XCTUnwrap(CGPDFDocument(provider))
        let page = try XCTUnwrap(document.page(at: 1))
        let bounds = page.getBoxRect(.mediaBox)
        let image = UIGraphicsImageRenderer(bounds: bounds).image { context in
            context.cgContext.translateBy(x: 0, y: bounds.height)
            context.cgContext.scaleBy(x: 1, y: -1)
            context.cgContext.drawPDFPage(page)
        }
        return UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            context.beginPage()
            image.draw(in: bounds)
            if pageNumber { ("1" as NSString).draw(at: CGPoint(x: 469, y: 680)) }
        }
    }

    func testScannedTitleKeepsShortMarkingsEvenWithASelectablePageNumber() async throws {
        for label in ["BPM 120", "Am7", "D.S.", "Intro", "Kim Su"] {
            let score = try await importFixture(scannedOpening(subtitle: label, pageNumber: label == "Am7"))
            let top = try XCTUnwrap(score.paper?.first?.opening).top * 704
            XCTAssertTrue((49...61).contains(top), "\(label) starts at \(top)")
        }
    }

    func testScannedTempoWithoutASeparateTitleRemainsVisible() async throws {
        let score = try await importFixture(scannedOpening(title: "BPM 120", subtitle: "Am7"))
        XCTAssertEqual(score.paper?.first?.opening?.top, 0)
    }

    func testBuild13OpeningGetsRecheckedWithoutChangingSavedRows() async throws {
        var score = try await importFixture(scannedOpening(subtitle: "BPM 120"))
        let old = #"{"aspect":1.408,"rows":[],"opening":{"top":0.175,"staffBottom":0.275}}"#
        score.paper?[0] = try JSONDecoder().decode(PageGeometry.self, from: Data(old.utf8))
        let book = Repertoire()
        book.open(score)
        let page = book.layout(for: CGSize(width: 700, height: 320)).current
        let top = try XCTUnwrap(page.sections.first?.first).top * 704
        XCTAssertTrue((49...61).contains(top), "reading starts at \(top)")
        XCTAssertEqual(book.selection, score)
        XCTAssertEqual(book.importedPages.first?.regions.first?.top, 0)
    }

    func testImageOnlyOpeningKeepsAWideInstructionBelowTheTitle() throws {
        let data = openingPDF(title: "Evening Song", subtitle: "Four-string bass · Standard tuning · 4/4")
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let pdf = try XCTUnwrap(CGPDFDocument(provider))
        let scan = try XCTUnwrap(pdf.page(at: 1).flatMap(PageScan.init))
        let opening = scan.opening(using: PrintedDirections(source: nil))
        XCTAssertTrue((49...61).contains(opening.top * 704), "reading starts at \(opening.top * 704)")
    }

    func testAddingRowsToAnOldFixedScoreHidesTheTitleImmediately() async throws {
        var score = try await importFixture(openingPDF(title: "Evening Song", subtitle: "Kim Su"))
        score.paper?[0].opening = nil
        let visits = score.rowSlices
        score.rowSlices = nil
        let book = Repertoire()
        book.open(score)
        XCTAssertFalse(book.useRows)
        score.rowSlices = visits
        try await book.save(score)
        XCTAssertTrue(book.useRows)
        let first = try XCTUnwrap(book.layout(for: CGSize(width: 700, height: 320)).pages.first?.sections.first?.first)
        XCTAssertTrue((77...112).contains(first.top * 704))
    }

    func testOpeningMusicIsNeverMistakenForTitleOrArtist() async throws {
        for subtitle in ["Standard tuning · 4/4", "Am7", "Am7 | G7", "D.S.", "D.S. al Coda", "BPM 120", "Intro", "mf"] {
            let score = try await importFixture(openingPDF(title: "Evening Song", subtitle: subtitle))
            let book = Repertoire()
            book.open(score)
            let first = try XCTUnwrap(book.layout(for: CGSize(width: 700, height: 320)).pages.first?.sections.first?.first)
            XCTAssertTrue((49...61).contains(first.top * 704), "\(subtitle) starts at \(first.top * 704)")
        }
        let score = try await importFixture(openingPDF(title: "BPM 120", subtitle: "Am7"))
        let book = Repertoire()
        book.open(score)
        XCTAssertEqual(book.layout(for: CGSize(width: 700, height: 320)).pages.first?.sections.first?.first?.top, 0)
    }

    func testNewImportFitsConnectedPartsInLandscapeBeforeAnyRecording() async throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 500, height: 704)).pdfData { context in
            context.beginPage()
            for y in [160, 220, 345, 405, 532, 592] {
                for i in 0..<5 {
                    context.cgContext.fill(CGRect(x: 25, y: y + 6 * i, width: 452, height: 1))
                }
            }
            for y in [160, 345, 532] {
                context.cgContext.fill(CGRect(x: 25, y: y, width: 1, height: 85))
            }
        }
        let score = try await importFixture(data)
        let printed = try XCTUnwrap(score.rowSlices)
        XCTAssertEqual(printed.count, 3)
        let book = Repertoire()
        book.open(score)
        book.display = ScoreDisplay()
        XCTAssertFalse(book.hasBacking)
        let portrait = CGSize(width: 400, height: 720)
        let landscape = CGSize(width: 750, height: 320)
        XCTAssertEqual(book.layout(for: portrait).current.visibleEnd, 3)
        let pages = book.layout(for: landscape).pages
        XCTAssertEqual(pages.count, 3)
        XCTAssertFalse(pages.contains(where: \.isOversized))
        for page in pages {
            XCTAssertLessThanOrEqual(page.canvasHeight(for: landscape.width), landscape.height + 0.01)
        }
        XCTAssertLessThan(try XCTUnwrap(pages.first).widthFraction, 1)
        XCTAssertEqual(try XCTUnwrap(pages.dropFirst().first).widthFraction, 1)
        book.turn(1, size: landscape)
        let visit = book.position
        XCTAssertEqual(visit, 1)
        let combined = book.layout(for: portrait).current
        XCTAssertTrue((combined.visibleStart..<combined.visibleEnd).contains(visit))
        XCTAssertEqual(book.layout(for: landscape).current.id, visit)
        book.display.options.percent = 55
        XCTAssertTrue(book.layout(for: landscape).pages.allSatisfy { $0.widthFraction <= 0.55 })
        XCTAssertEqual(book.display.options.percent, 55)
        XCTAssertEqual(book.selection?.rowSlices, printed)
    }

    func testRescanningAnOlderScorePreservesItsEditsTimingAndSyncIdentity() async throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 488, height: 622)).pdfData { context in
            context.beginPage()
            for y in [95, 232, 368, 490] {
                for i in 0..<5 {
                    context.cgContext.fill(CGRect(x: 28, y: y + i * 6, width: 432, height: 1))
                }
            }
        }
        let library = ScoreLibrary.shared
        var old = try await importFixture(data)
        XCTAssertFalse(old.canRescanCopy)
        old.lineScanVersion = nil
        old.hasEditedOrder = true
        old.rowSlices = [ScoreSlice(page: 1, top: 0.52), ScoreSlice(page: 1, bottom: 0.52)]
        try await library.save(old)
        let key = try await library.turnKey(for: old)
        let store = BackingStore(score: old)
        var track = BackingTrack(name: "Test", source: .score)
        var rows = RowTiming(score: old)
        try rows.mark(visit: 1, at: 13.5)
        track.rowTiming = rows
        track.method = .line
        let timing = ScoreTiming(track)
        try store.saveTiming(timing, replacing: nil)
        let timingBytes = try Data(contentsOf: store.timingURL)
        let metadata = old.url.deletingLastPathComponent().appending(path: "score.json")
        let metadataBytes = try Data(contentsOf: metadata)
        let originalID = old.id
        let oldLibrary = try await library.list()
        let reopened = try XCTUnwrap(oldLibrary.first { $0.id == originalID })
        XCTAssertTrue(reopened.canRescanCopy)
        let copy = try await library.rescanCopy(of: reopened)
        addTeardownBlock { try await library.remove(copy) }
        XCTAssertFalse(copy.canRescanCopy)
        XCTAssertEqual(copy.rowSlices?.count, 4)
        XCTAssertNotEqual(copy.id, old.id)
        XCTAssertEqual(copy.syncVariant, copy.id)
        let copyKey = try await library.turnKey(for: copy)
        let originalKey = try await library.turnKey(for: old)
        XCTAssertNotEqual(copyKey, key)
        XCTAssertEqual(originalKey, key)
        XCTAssertEqual(try Data(contentsOf: copy.url), data)
        XCTAssertNil(try BackingStore(score: copy).loadTiming())
        XCTAssertEqual(try Data(contentsOf: old.url), data)
        XCTAssertEqual(try Data(contentsOf: metadata), metadataBytes)
        XCTAssertEqual(try Data(contentsOf: store.timingURL), timingBytes)
        XCTAssertEqual(try store.loadTiming(), timing)
        let after = try await library.list()
        XCTAssertEqual(after.first { $0.id == old.id }, old)
        XCTAssertEqual(after.first { $0.id == copy.id }, copy)
        XCTAssertEqual(after.count, oldLibrary.count + 1)
        let editCopy = try await library.importPDF(from: copy.url, copyOf: copy)
        addTeardownBlock { try await library.remove(editCopy) }
        XCTAssertFalse(editCopy.canRescanCopy)
        XCTAssertEqual(editCopy.rowSlices, copy.rowSlices)
    }

    private func importFixture(_ data: Data) async throws -> SavedScore {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".pdf")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let score = try await ScoreLibrary.shared.importPDF(from: url)
        addTeardownBlock { try await ScoreLibrary.shared.remove(score) }
        return score
    }

    func testShortLastPageSeparatesTwoSystemsAboveDistantCredits() throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 360, height: 510)).pdfData { context in
            context.beginPage()
            let pen = context.cgContext
            for top in [30, 91] {
                for line in 0..<5 {
                    pen.fill(CGRect(x: 25, y: top + 3 * line, width: 310, height: 1))
                }
            }
            // Leave two empty scan lines between the music, then a much wider
            // blank gap before the irregular horizontal bands of footer text.
            pen.fill(CGRect(x: 90, y: 43, width: 4, height: 19))
            pen.fill(CGRect(x: 120, y: 64, width: 4, height: 27))
            for (y, h) in [(463, 5), (472, 2), (478, 4), (486, 4)] {
                pen.fill(CGRect(x: 38, y: y, width: 280, height: h))
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let pdf = try XCTUnwrap(CGPDFDocument(provider))
        let page = try XCTUnwrap(pdf.page(at: 1))
        let rows = PDFLayout.suggestedRows([ScoreSlice(page: 1)], paper: [PageGeometry(page)])
        XCTAssertEqual(rows.count, 2)
        let cut = try XCTUnwrap(rows.first).bottom * 510
        XCTAssertTrue((62...64).contains(cut))
        XCTAssertEqual(rows.last?.bottom, 1)
    }

    func testRegularSoloRunKeepsNarrowAndObscuredLastGap() throws {
        let starts = [45, 87, 123, 166, 208]
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 360, height: 270)).pdfData { context in
            context.beginPage()
            let pen = context.cgContext
            for top in starts {
                for line in 0..<5 {
                    pen.fill(CGRect(x: 24, y: top + line * 4, width: 312, height: 1))
                }
            }
            // The last staff has two rules obscured by a beam. Fingering in
            // different columns leaves no entirely white row in either gap.
            pen.fill(CGRect(x: 24, y: 208, width: 312, height: 5))
            for i in [1, 3] {
                let a = starts[i] + 17, b = starts[i + 1], mid = (a + b) / 2
                pen.fill(CGRect(x: 54, y: a, width: 2, height: mid - a))
                pen.fill(CGRect(x: 160, y: mid, width: 2, height: b - mid))
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let pdf = try XCTUnwrap(CGPDFDocument(provider))
        let page = try XCTUnwrap(pdf.page(at: 1))
        let rows = PDFLayout.suggestedRows([ScoreSlice(page: 1)], paper: [PageGeometry(page)])
        XCTAssertEqual(rows.count, starts.count)
        for (row, top) in zip(rows, starts) {
            XCTAssertLessThanOrEqual(row.top, Double(top) / 270)
            XCTAssertGreaterThanOrEqual(row.bottom, Double(top + 17) / 270)
        }
    }

    func testLightFingeringBetweenSeparateStavesDoesNotEraseACut() throws {
        // At thumbnail size several short stems and fingerings can cover
        // 4–5% of every scanline, without any stroke joining two staves.
        for (inkWidth, expected) in [(16, 4), (36, 3)] {
            let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 360, height: 240)).pdfData { context in
                context.beginPage()
                for y in [28, 68, 108, 148] {
                    for line in 0..<5 {
                        context.cgContext.fill(CGRect(x: 26, y: y + 3 * line, width: 308, height: 1))
                    }
                }
                for i in 0..<4 {
                    context.cgContext.fill(CGRect(x: 48 + 65 * i, y: 81, width: inkWidth / 4, height: 14))
                    context.cgContext.fill(CGRect(x: 83 + 65 * i, y: 95, width: inkWidth / 4, height: 13))
                }
            }
            let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
            let pdf = try XCTUnwrap(CGPDFDocument(provider))
            let page = try XCTUnwrap(pdf.page(at: 1))
            let rows = PDFLayout.suggestedRows([ScoreSlice(page: 1)], paper: [PageGeometry(page)])
            XCTAssertEqual(rows.count, expected)
            if inkWidth == 16 { XCTAssertTrue((81...108).contains(rows[1].bottom * 240)) }
        }
    }

    func testPreCancelledScanThrowsCancellation() async throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 600)).pdfData {
            $0.beginPage()
        }
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let document = try XCTUnwrap(CGPDFDocument(provider))
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try ScoreScan.read([ScoreSlice(page: 1)], in: document)
        }

        do {
            _ = try await task.value
            XCTFail("취소된 스캔이 결과를 반환했습니다.")
        } catch is CancellationError {}
    }

    func testScanWithoutBarCandidatesKeepsBlankAndEmptyTabRows() throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 600)).pdfData { context in
            context.beginPage()
            context.beginPage()
            for line in 0..<6 {
                context.cgContext.fill(CGRect(x: 22, y: 100 + line * 6, width: 356, height: 1))
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let document = try XCTUnwrap(CGPDFDocument(provider))

        let result = try ScoreScan.read([ScoreSlice(page: 1), ScoreSlice(page: 2)], in: document)

        XCTAssertEqual(result, [RowSigns(), RowSigns(rests: true)])
    }

    func testScanSkipsStaffWithoutSharedExtent() throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 600)).pdfData { context in
            context.beginPage()
            for line in 0..<6 {
                for third in 0..<3 where third != line % 3 {
                    context.cgContext.fill(CGRect(x: Double(third) * 400 / 3, y: Double(100 + line * 6),
                                                 width: 400.0 / 3, height: 1))
                }
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let document = try XCTUnwrap(CGPDFDocument(provider))

        let result = try ScoreScan.read([ScoreSlice(page: 1)], in: document)

        XCTAssertEqual(result, [RowSigns()])
    }

    func testLyricOnlyRowAndBlankPageSurviveImport() async throws {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".pdf")
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 600)).pdfData { context in
            context.beginPage()
            for y in [50, 440] {
                for i in 0..<5 {
                    context.cgContext.fill(CGRect(x: 22, y: y + i * 6, width: 356, height: 2))
                }
            }
            ("쉼" as NSString).draw(at: CGPoint(x: 55, y: 209), withAttributes: [.font: UIFont.systemFont(ofSize: 18)])
            context.beginPage()
        }
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let score = try await ScoreLibrary.shared.importPDF(from: url)
        addTeardownBlock { try await ScoreLibrary.shared.remove(score) }
        let rows = try XCTUnwrap(score.rowSlices)
        XCTAssertEqual(rows.map(\.page), [1, 1, 1, 2])
        guard rows.count == 4 else { return }
        XCTAssertEqual(rows[0].top, 0)
        XCTAssertEqual(rows[2].bottom, 1)
        XCTAssertEqual(rows[1].top, rows[0].bottom)
        XCTAssertEqual(rows[1].bottom, rows[2].top)
        XCTAssertLessThan(rows[1].top, 209.0 / 600)
        XCTAssertGreaterThan(rows[1].bottom, 230.0 / 600)
        XCTAssertEqual(rows[3].bottom - rows[3].top, 1)
        XCTAssertEqual(score.slices.count, 2)
    }

    func testApplicationShipsWithoutMyPDFs() {
        XCTAssertTrue((Bundle.main.urls(forResourcesWithExtension: "pdf", subdirectory: nil) ?? []).isEmpty)
    }

    func testMixedBlankAndSparseGapsBetweenSingleStavesKeepSystemsAndFooter() throws {
        for count in [4, 6] {
            let starts = (0..<count).map { 60 + $0 * 45 }
            let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 360, height: 510)).pdfData { context in
                context.beginPage()
                for top in starts {
                    for line in 0..<5 {
                        context.cgContext.fill(CGRect(x: 24, y: top + line * 3, width: 312, height: line % 2 + 1))
                    }
                }
                for (index, top) in starts.dropLast().enumerated() where index != 1 {
                    // Fingering and stems overlap vertically at different columns. Every
                    // row has ink, but no mark connects the two complete staves.
                    context.cgContext.fill(CGRect(x: 80, y: top + 13, width: 8, height: 17))
                    context.cgContext.fill(CGRect(x: 180, y: top + 29, width: 8, height: 16))
                }
                // Dense footer text must not determine the spacing of musical systems.
                for (y, height) in [(450, 1), (455, 4), (464, 3), (472, 3), (478, 1)] {
                    context.cgContext.fill(CGRect(x: 30, y: y, width: 300, height: height))
                }
            }
            let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
            let document = try XCTUnwrap(CGPDFDocument(provider))
            let page = try XCTUnwrap(document.page(at: 1))
            let rows = PDFLayout.suggestedRows([ScoreSlice(page: 1)], paper: [PageGeometry(page)])
            XCTAssertEqual(rows.count, count)
            let owners = starts.map { top in
                rows.firstIndex { $0.top <= Double(top) / 510 && $0.bottom >= Double(top + 13) / 510 }
            }
            XCTAssertFalse(owners.contains(nil))
            XCTAssertEqual(Set(owners.compactMap { $0 }).count, count)
            XCTAssertEqual(rows.first?.top, 0)
            XCTAssertEqual(rows.last?.bottom, 1)
            XCTAssertLessThan(try XCTUnwrap(rows.last).top, 450.0 / 510)
            for (upper, lower) in zip(rows, rows.dropFirst()) { XCTAssertEqual(upper.bottom, lower.top) }
        }
    }

    func testPairedStavesStayTogetherAcrossTightGapsAndADenseFooter() throws {
        try checkPairedStaves(beamHeight: 0)
    }

    func testBeamThickeningAnOuterRuleDoesNotMergePianoSystems() throws {
        try checkPairedStaves(beamHeight: 1)
        try checkPairedStaves(beamHeight: 2)
    }

    private func checkPairedStaves(beamHeight: Int) throws {
        let starts = [45, 109, 173, 237]
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 360, height: 510)).pdfData { context in
            context.beginPage()
            let ink = context.cgContext
            for top in starts {
                for staff in [top, top + 30] {
                    for line in 0..<5 {
                        ink.fill(CGRect(x: 24, y: staff + line * 3, width: 312, height: 1))
                    }
                }
                for x in [24, 150, 335] {
                    ink.fill(CGRect(x: x, y: top, width: 1, height: 43))
                }
            }
            if beamHeight > 0 {
                // A beam can look like a sixth rule or fuse with the first.
                ink.fill(CGRect(x: 40, y: 43, width: 100, height: beamHeight))
                ink.fill(CGRect(x: 160, y: 43, width: 160, height: beamHeight))
            }
            // One gap has no completely white scanline, another has only five.
            // The tallest gap is above footer text, not between two systems.
            ink.fill(CGRect(x: 55, y: 88, width: 3, height: 12))
            ink.fill(CGRect(x: 208, y: 99, width: 3, height: 10))
            ink.fill(CGRect(x: 205, y: 152, width: 2, height: 16))
            for (y, height) in [(450, 1), (455, 4), (464, 3), (472, 3), (478, 1)] {
                ink.fill(CGRect(x: 30, y: y, width: 300, height: height))
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let document = try XCTUnwrap(CGPDFDocument(provider))
        let page = try XCTUnwrap(document.page(at: 1))
        let rows = PDFLayout.suggestedRows([ScoreSlice(page: 1)], paper: [PageGeometry(page)])
        XCTAssertEqual(rows.count, starts.count)
        for (top, row) in zip(starts, rows) {
            XCTAssertLessThanOrEqual(row.top, Double(top) / 510)
            XCTAssertGreaterThanOrEqual(row.bottom, Double(top + 43) / 510)
        }
        XCTAssertEqual(rows.last?.bottom, 1)
    }

    func testFourStringTabEndsTheSystemWhenFingeringFillsTheNextGap() throws {
        let starts = [24, 120, 216]
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 360, height: 330)).pdfData { context in
            context.beginPage()
            let ink = context.cgContext
            for top in starts {
                for offset in [0, 32] {
                    for line in 0..<5 {
                        ink.fill(CGRect(x: 24, y: top + offset + line * 3, width: 312, height: 1))
                    }
                }
                for line in 0..<4 {
                    ink.fill(CGRect(x: 24, y: top + 63 + line * 4, width: 312, height: 1))
                }
                ink.fill(CGRect(x: 24, y: top, width: 1, height: 76))
            }
            // No white scanline between the first TAB and the next staff.
            ink.fill(CGRect(x: 50, y: 100, width: 3, height: 10))
            ink.fill(CGRect(x: 95, y: 110, width: 3, height: 10))
        }
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let pdf = try XCTUnwrap(CGPDFDocument(provider))
        let page = try XCTUnwrap(pdf.page(at: 1))
        let rows = PDFLayout.suggestedRows([ScoreSlice(page: 1)], paper: [PageGeometry(page)])
        XCTAssertEqual(rows.count, starts.count)
        for (row, top) in zip(rows, starts) {
            XCTAssertLessThanOrEqual(row.top, Double(top) / 330)
            XCTAssertGreaterThanOrEqual(row.bottom, Double(top + 76) / 330)
        }
    }

    func testNearbyBeamsAndFingeringDoNotMergeRegularSoloSystems() throws {
        let starts = [45, 85, 125, 165]
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 360, height: 260)).pdfData { context in
            context.beginPage()
            let ink = context.cgContext
            for top in starts {
                for line in 0..<5 {
                    ink.fill(CGRect(x: 24, y: top + line * 3, width: 312, height: 1))
                }
            }
            // These unrelated marks leave a few percent of each scanline dark.
            ink.fill(CGRect(x: 50, y: 58, width: 12, height: 14))
            ink.fill(CGRect(x: 120, y: 71, width: 12, height: 14))
            // A beam close to the next staff can look like an extra line.
            ink.fill(CGRect(x: 50, y: 117, width: 260, height: 4))
            ink.fill(CGRect(x: 80, y: 98, width: 2, height: 20))
            ink.fill(CGRect(x: 225, y: 120, width: 2, height: 5))
        }
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let document = try XCTUnwrap(CGPDFDocument(provider))
        let rows = PDFLayout.suggestedRows([ScoreSlice(page: 1)], paper: [PageGeometry(try XCTUnwrap(document.page(at: 1)))])
        XCTAssertEqual(rows.count, starts.count)
        for (row, top) in zip(rows, starts) {
            XCTAssertLessThanOrEqual(row.top, Double(top) / 260)
            XCTAssertGreaterThanOrEqual(row.bottom, Double(top + 13) / 260)
        }
    }

    func testOneObscuredMiddleStaffDoesNotSuppressShortGapsElsewhere() throws {
        let starts = [40, 87, 134, 181, 228]
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 360, height: 300)).pdfData { context in
            context.beginPage()
            let ink = context.cgContext
            for top in starts {
                for line in 0..<5 {
                    ink.fill(CGRect(x: 24, y: top + line * 3, width: 312, height: 1))
                }
            }
            // At thumbnail size two rules in the middle staff fuse. Each gap
            // is still between separate systems, even the short one at the top.
            ink.fill(CGRect(x: 24, y: 134, width: 312, height: 4))
            ink.fill(CGRect(x: 100, y: 53, width: 2, height: 32))
        }
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let document = try XCTUnwrap(CGPDFDocument(provider))
        let page = try XCTUnwrap(document.page(at: 1))
        let rows = PDFLayout.suggestedRows([ScoreSlice(page: 1)], paper: [PageGeometry(page)])
        XCTAssertEqual(rows.count, starts.count)
        for (row, top) in zip(rows, starts) {
            XCTAssertLessThanOrEqual(row.top, Double(top) / 300)
            XCTAssertGreaterThanOrEqual(row.bottom, Double(top + 13) / 300)
        }
    }

    func testRegularStaffBelowLongBlankGapRemainsMusic() throws {
        let starts = [60, 105, 150, 195, 450]
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 360, height: 510)).pdfData { context in
            context.beginPage()
            for top in starts {
                for line in 0..<5 {
                    context.cgContext.fill(CGRect(x: 24, y: top + line * 3, width: 312, height: line % 2 + 1))
                }
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let document = try XCTUnwrap(CGPDFDocument(provider))
        let page = try XCTUnwrap(document.page(at: 1))
        let rows = PDFLayout.suggestedRows([ScoreSlice(page: 1)], paper: [PageGeometry(page)])
        XCTAssertEqual(rows.count, starts.count)
        for top in starts {
            XCTAssertEqual(rows.filter { $0.top <= Double(top) / 510 && $0.bottom >= Double(top + 13) / 510 }.count, 1)
        }
        XCTAssertEqual(rows.last?.bottom, 1)
    }

    func testWidelySpacedStavesJoinedByBarlinesStayInTheirSystems() throws {
        let starts = [45, 90, 175, 220]
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 360, height: 510)).pdfData { context in
            context.beginPage()
            for top in starts {
                for line in 0..<5 {
                    context.cgContext.fill(CGRect(x: 24, y: top + line * 3, width: 312, height: 1))
                }
            }
            for top in [45, 175] {
                context.cgContext.fill(CGRect(x: 24, y: top, width: 1, height: 58))
                context.cgContext.fill(CGRect(x: 335, y: top, width: 1, height: 58))
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let document = try XCTUnwrap(CGPDFDocument(provider))
        let page = try XCTUnwrap(document.page(at: 1))
        let rows = PDFLayout.suggestedRows([ScoreSlice(page: 1)], paper: [PageGeometry(page)])
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows[0].top <= 45.0 / 510 && rows[0].bottom >= 103.0 / 510)
        XCTAssertTrue(rows[1].top <= 175.0 / 510 && rows[1].bottom >= 233.0 / 510)
    }

    func testRowBoundariesAndRepeatLeaveLegacyCardsAndSourceIntact() async throws {
        let library = ScoreLibrary()
        let original = try await arrangedScore(.start)
        let copy = try await library.importPDF(from: original.url, copyOf: original)
        addTeardownBlock { try await library.remove(copy) }
        let draft = ArrangementDraft(copy)
        draft.suggestRows(using: try XCTUnwrap(copy.paper))
        XCTAssertTrue(draft.usesRows)
        XCTAssertGreaterThan(draft.slices.count, 10)
        let first = draft.slices[0]
        let second = draft.slices[1]
        let cut = (first.bottom + second.bottom) / 2
        draft.moveSeam(after: 0, to: cut)
        XCTAssertEqual(draft.slices[0].bottom, cut)
        XCTAssertEqual(draft.slices[1].top, cut)
        draft.moveSeam(after: 0, to: -1)
        XCTAssertEqual(draft.slices[0].bottom, cut)
        let prior = draft.slices
        draft.insertRepeat(from: 0, through: 1, after: 4)
        XCTAssertEqual(draft.slices.count, prior.count + 2)
        XCTAssertEqual(draft.slices[5...6].map(\.regions), prior[0...1].map(\.regions))
        XCTAssertEqual(Set(draft.slices.map(\.id)).count, draft.slices.count)
        XCTAssertEqual(draft.edited.slices, copy.slices)
        let unchanged = try await library.list()
        XCTAssertTrue(unchanged.contains(copy))
        try await library.save(draft.edited)
        let loaded = try await library.list()
        XCTAssertTrue(loaded.contains(draft.edited))
        XCTAssertEqual(try Data(contentsOf: original.url), try Data(contentsOf: copy.url))
    }

    func testJoinAcrossPagesAndTrimTheSeam() throws {
        let draft = ArrangementDraft(SavedScore(title: "이어 보기", slices: [ScoreSlice(page: 1), ScoreSlice(page: 2)]))
        draft.join()
        XCTAssertEqual(draft.slices.count, 1)
        draft.set(.top, to: 0.4)
        draft.set(.bottom, to: 0.65)
        draft.split()
        XCTAssertEqual(draft.slices.map(\.page), [1, 2])
        XCTAssertEqual(try XCTUnwrap(draft.slices.first).top, 0.8, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(draft.slices.last).bottom, 0.3, accuracy: 0.001)
    }

    func testTrimmedStackKeepsBothPagesAfterDuplicateDragAndReopen() async throws {
        let library = ScoreLibrary()
        let imported = try await arrangedScore(.start)
        let copy = try await library.importPDF(from: imported.url, copyOf: imported)
        addTeardownBlock { try await library.remove(copy) }
        XCTAssertNil(copy.arrangement)
        let draft = ArrangementDraft(copy)
        draft.join { $0 == 1 ? 2 : 1 }
        draft.set(.top, to: 0.5)
        draft.set(.bottom, to: 0.8)
        let first = try XCTUnwrap(draft.selected)
        draft.duplicate()
        let duplicate = try XCTUnwrap(draft.selectedID)
        XCTAssertNotEqual(duplicate, first.id)
        XCTAssertTrue(draft.drop(duplicate, onto: draft.slices[2].id))
        XCTAssertFalse(draft.drop(UUID(), onto: first.id))
        try await library.save(draft.edited)
        let record = try await ScoreLibrary().list().first { $0.id == copy.id }
        let saved = try XCTUnwrap(record)
        XCTAssertEqual(saved.slices.prefix(3).map(\.page), [1, 3, 1])
        let visible = saved.slices[0].regions
        XCTAssertEqual(visible.map(\.page), [1, 2])
        XCTAssertEqual(visible.first?.top, 0.75)
        XCTAssertEqual(try XCTUnwrap(visible.last?.bottom), 0.4, accuracy: 0.0001)
        XCTAssertEqual(saved.slices[2].regions, visible)
        XCTAssertEqual(try Data(contentsOf: copy.url), try Data(contentsOf: imported.url))
    }

    func testLegacySinglePageDecodesAndInvalidSecondPageIsRejected() throws {
        let bytes = Data(#"{"id":"8B20CBD2-A4CE-41AC-B861-85B4A312B8BC","page":1,"top":0.25,"bottom":0.9}"#.utf8)
        let slice = try JSONDecoder().decode(ScoreSlice.self, from: bytes)
        XCTAssertTrue(slice.isValid(pageCount: 1))
        XCTAssertEqual(slice.boundsLabel, "25–90%")
        let joined = slice.joined(with: ScoreSlice(page: 2), aspect: { _ in 1.4 })
        XCTAssertFalse(joined.isValid(pageCount: 1))
    }

    func testCopyTitlesTakeSmallestFreeNumberAndSkipManualTitles() {
        let title = ScoreLibrary.copyTitle
        XCTAssertEqual(title("곡", []), "곡 사본")
        XCTAssertEqual(title("곡", ["곡 사본"]), "곡 사본 2")
        XCTAssertEqual(title("곡", ["곡 사본", "곡 사본 2"]), "곡 사본 3")
        // A manual title and a gap: 2 is free again, 3 is taken by hand.
        let taken: Set = ["곡 사본", "곡 사본 3", "곡 사본 2 트랙"]
        XCTAssertEqual(title("곡", taken), "곡 사본 2")
        XCTAssertEqual(title("곡", taken.union(["곡 사본 2"])), "곡 사본 4")
        XCTAssertEqual(title("곡", ["곡 사본 2"]), "곡 사본")
    }

    @MainActor func testShelfPersistsVisitsAndFavoritesAndSearchesRenamedArtist() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let shelf = LibraryShelf(defaults: defaults)
        var a = SavedScore(title: "첫 곡", slices: [ScoreSlice(page: 1)])
        a.arrangement = .horizon
        let b = SavedScore(title: "다음 곡", slices: [ScoreSlice(page: 1)])
        let c = SavedScore(title: "앙코르", slices: [ScoreSlice(page: 1)])
        shelf.visited(b.id)
        shelf.visited(a.id)
        shelf.visited(b.id)
        shelf.toggle(c.id)
        let restored = LibraryShelf(defaults: defaults)
        XCTAssertEqual(restored.matches([a,b,c]).map(\.id), [c.id,a.id,b.id])
        restored.filter = .recent
        XCTAssertEqual(restored.matches([a,b,c]), [b,a])
        restored.search = " BACK NUMBER "
        XCTAssertEqual(restored.matches([a,b,c]), [a])
        restored.forget([b.id,c.id])
        let after = LibraryShelf(defaults: defaults)
        XCTAssertEqual(after.recent, [a.id])
        XCTAssertTrue(after.favorites.isEmpty)
    }

    func testRenamingPreservesLatestEditAndBackingIndex() async throws {
        let library = ScoreLibrary()
        var item = try await importOwned(using: library)
        let store = BackingStore(score: item)
        let audio = BackingTrack(name: "MR", source: .audio("wav"))
        let video = BackingTrack(name: "시점", source: .youtube("M7lc1UVf-VE"), cues: [2, 14])
        try store.save([audio, video])
        item.slices.reverse()
        try await library.save(item)
        let changed = try await library.rename(item.id, to: "  새로운 제목  ")
        XCTAssertEqual(changed.title, "새로운 제목")
        XCTAssertEqual(changed.slices, item.slices)
        XCTAssertEqual(try store.load(), [audio,video])
        let labels = await library.backingLabels(for: [changed])
        XCTAssertEqual(labels[item.id], "YouTube · 음원")
    }

    @MainActor func testPartialRemovalOnlyForgetsSuccessfulItemsAndDoesNotDetachOtherMusic() async throws {
        let library = ScoreLibrary.shared
        let a = try await importOwned(using: library)
        let b = try await importOwned(using: library)
        let c = try await importOwned(using: library)
        let book = Repertoire()
        await book.loadScores()
        book.open(c)
        defer { book.shelf.forget([a.id,b.id,c.id]) }
        book.shelf.toggle(a.id)
        book.shelf.toggle(b.id)
        let session = try XCTUnwrap(book.backing)
        let track = BackingTrack(name: "연주", source: .youtube("M7lc1UVf-VE"))
        try session.select(track)
        let metadata = b.url.deletingLastPathComponent().appending(path: "score.json")
        let saved = try Data(contentsOf: metadata)
        try Data("invalid".utf8).write(to: metadata, options: .atomic)
        await book.remove([a,b])
        try saved.write(to: metadata, options: .atomic)
        XCTAssertNotNil(book.error)
        XCTAssertFalse(book.scores.contains(a))
        XCTAssertTrue(book.scores.contains(b))
        XCTAssertFalse(book.shelf.favorites.contains(a.id))
        XCTAssertTrue(book.shelf.favorites.contains(b.id))
        XCTAssertEqual(book.backing?.active?.id, track.id)
        XCTAssertEqual(book.selection?.id, c.id)
    }

    func testCopyOfCopyReusesBaseInsteadOfPilingSuffixes() {
        let title = ScoreLibrary.copyTitle
        XCTAssertEqual(title("곡 사본", ["곡", "곡 사본"]), "곡 사본 2")
        XCTAssertEqual(title("곡 사본 2", ["곡", "곡 사본", "곡 사본 2"]), "곡 사본 3")
        // Not copy suffixes: a lone "사본", a title ending in 1, or a plain number stay whole.
        XCTAssertEqual(title("사본", []), "사본 사본")
        XCTAssertEqual(title("곡 사본 1", []), "곡 사본 1 사본")
        XCTAssertEqual(title("Take 2", []), "Take 2 사본")
    }

    func testCopyTitlesNeverExceedTheLimitAndStayUnique() {
        let limit = ScoreLibrary.copyTitleLimit
        let long = String(repeating: "가", count: 300)
        let first = ScoreLibrary.copyTitle(of: long, avoiding: [])
        XCTAssertEqual(first, String(repeating: "가", count: limit - 3) + " 사본")
        XCTAssertEqual(first.count, limit)
        let second = ScoreLibrary.copyTitle(of: long, avoiding: [first])
        XCTAssertEqual(second, String(repeating: "가", count: limit - 5) + " 사본 2")
        XCTAssertEqual(second.count, limit)
        // A copy of a trimmed copy rebuilds from what remains of the title and still avoids both.
        let third = ScoreLibrary.copyTitle(of: second, avoiding: [first, second])
        XCTAssertEqual(third, String(repeating: "가", count: limit - 5) + " 사본")
        XCTAssertEqual(ScoreLibrary.copyTitle(of: second, avoiding: [first, second, third]),
                       String(repeating: "가", count: limit - 5) + " 사본 3")
        // A cut that lands on spaces drops them instead of leaving a double space.
        let spaced = String(repeating: "가", count: limit - 5) + "  끝끝끝"
        XCTAssertEqual(ScoreLibrary.copyTitle(of: spaced, avoiding: []),
                       String(repeating: "가", count: limit - 5) + " 사본")
    }

    func testRepeatedCopiesOfSavedScoreGetDistinctTitlesAndLeaveOthersUnchanged() async throws {
        let library = ScoreLibrary()
        var original = try await importOwned(using: library)
        original.title = "사본시험 \(UUID().uuidString)"
        try await library.save(original)
        let metadata = original.url.deletingLastPathComponent().appending(path: "score.json")
        let saved = try Data(contentsOf: metadata)
        var copies: [SavedScore] = []
        for _ in 0..<2 {
            let copy = try await library.importPDF(from: original.url, copyOf: original)
            addTeardownBlock { try await library.remove(copy) }
            copies.append(copy)
        }
        let ofCopy = try await library.importPDF(from: copies[1].url, copyOf: copies[1])
        addTeardownBlock { try await library.remove(ofCopy) }
        XCTAssertEqual(copies.map(\.title), ["\(original.title) 사본", "\(original.title) 사본 2"])
        XCTAssertEqual(ofCopy.title, "\(original.title) 사본 3")
        XCTAssertEqual(try Data(contentsOf: metadata), saved)
        let titles = try await ScoreLibrary().list().map(\.title)
        XCTAssertEqual(titles.filter { $0.hasPrefix(original.title) }.count, 4)
    }

    private struct StoredRecord: Decodable {
        let score: SavedScore
        let pageCount: Int
    }

    private func importOwned(using library: ScoreLibrary, from source: URL? = nil) async throws -> SavedScore {
        let score = try await library.importPDF(from: source ?? scorePDF())
        addTeardownBlock {
            if FileManager.default.fileExists(atPath: score.url.path) {
                try await library.remove(score)
            }
        }
        return score
    }

    func testListingNeverDrawsACoverAndOpeningRestoresAMissingOne() async throws {
        let library = ScoreLibrary()
        let score = try await importOwned(using: library)
        let imported = try XCTUnwrap(UIImage(contentsOfFile: score.coverURL.path)?.cgImage)
        XCTAssertEqual([imported.width, imported.height], [ScoreCover.side, ScoreCover.side])

        try FileManager.default.removeItem(at: score.coverURL)
        let listed = try await ScoreLibrary().list()
        XCTAssertTrue(listed.contains(score))
        XCTAssertFalse(FileManager.default.fileExists(atPath: score.coverURL.path))

        let restored = await library.addMissingCover(to: score)
        XCTAssertTrue(restored)
        XCTAssertNotNil(UIImage(contentsOfFile: score.coverURL.path))
        let again = await library.addMissingCover(to: score)
        XCTAssertFalse(again)
    }

    func testEditedTurnsPersistAcrossLibraryInstancesWithoutReplacingPDFOrSource() async throws {
        let source = try scorePDF()
        let sourceBytes = try Data(contentsOf: source)
        let pageCount = try XCTUnwrap(CGPDFDocument(source as CFURL)).numberOfPages
        let library = ScoreLibrary()
        let imported = try await importOwned(using: library, from: source)
        XCTAssertEqual(imported.slices.map(\.page), Array(1...pageCount))
        XCTAssertTrue(imported.slices.allSatisfy { $0.top == 0 && $0.bottom == 1 })
        XCTAssertEqual(Set(imported.slices.map(\.id)).count, pageCount)
        XCTAssertNotEqual(imported.url, source)
        let before = try FileManager.default.attributesOfItem(atPath: imported.url.path)
        let fileNumber = try XCTUnwrap(before[.systemFileNumber] as? NSNumber)
        let modified = try XCTUnwrap(before[.modificationDate] as? Date)

        var edited = imported
        edited.title = "../../연습/새 악보"
        edited.slices = [
            ScoreSlice(page: pageCount, top: 0.1, bottom: 0.6),
            try XCTUnwrap(imported.slices.first),
            ScoreSlice(page: 1, top: 0.5, bottom: 1)
        ]
        try await library.save(edited)
        let reopened = try await ScoreLibrary().list().first { $0.id == imported.id }
        XCTAssertEqual(reopened, edited)
        XCTAssertEqual(reopened?.url, imported.url)
        let metadataURL = imported.url.deletingLastPathComponent().appending(path: "score.json")
        let metadata = try Data(contentsOf: metadataURL)
        let stored = try JSONDecoder().decode(StoredRecord.self, from: metadata)
        let decoded = stored.score
        XCTAssertEqual(decoded, edited)
        XCTAssertEqual(stored.pageCount, pageCount)
        let copiedBytes = try Data(contentsOf: imported.url)
        let sourceAfter = try Data(contentsOf: source)
        let after = try FileManager.default.attributesOfItem(atPath: imported.url.path)
        XCTAssertEqual(copiedBytes, sourceBytes)
        XCTAssertEqual(sourceAfter, sourceBytes)
        XCTAssertEqual(after[.systemFileNumber] as? NSNumber, fileNumber)
        XCTAssertEqual(after[.modificationDate] as? Date, modified)
        print("보관함 저장 id=\(edited.id) 제목=\(edited.title) 구간=\(edited.slices.count) "
              + "페이지=\(stored.pageCount) JSON=\(metadata.count)바이트 메타동일=\(decoded == edited) "
              + "재열기동일=\(reopened == edited) PDF동일=\(copiedBytes == sourceBytes) "
              + "원본동일=\(sourceAfter == sourceBytes) 파일번호동일="
              + "\(after[.systemFileNumber] as? NSNumber == fileNumber)")
    }

    func testRecordingTurnsWritesOnlyScoreTimingAndReopensWithoutChangingEitherPDF() async throws {
        let bundledPDF = try scorePDF()
        let source = try Data(contentsOf: bundledPDF)
        let score = try await importOwned(using: ScoreLibrary(), from: bundledPDF)
        let metadata = score.url.deletingLastPathComponent().appending(path: "score.json")
        let originalMetadata = try Data(contentsOf: metadata)
        let track = BackingTrack(name: "연습", source: .youtube("M7lc1UVf-VE"))
        let session = BackingSession(score: score)
        try session.select(track)
        session.configure(entries: [0, 2, 4], retained: [0, 1, 1], responsive: true)
        session.update(time: 11.36, length: 90, running: true)
        session.recordNextTurn(pageCount: 3, wide: false)
        session.disconnect()

        let reopened = BackingSession(score: score)
        defer { reopened.disconnect() }
        try reopened.useScoreClock()
        reopened.configure(entries: [0, 2, 4], retained: [0, 1, 1], responsive: true)
        reopened.seek(11.3)
        XCTAssertEqual(reopened.page, 0)
        reopened.seek(11.4)
        XCTAssertEqual(reopened.page, 1)
        XCTAssertEqual(try Data(contentsOf: bundledPDF), source)
        XCTAssertEqual(try Data(contentsOf: score.url), source)
        XCTAssertEqual(try Data(contentsOf: metadata), originalMetadata)
        BackingSession.forgetLastTrack(for: score.id)
    }

    func testEachImportOwnsItsCopyAndRemovalPreservesOtherCopyAndBundledSource() async throws {
        let bundledPDF = try scorePDF()
        let original = try Data(contentsOf: bundledPDF)
        let library = ScoreLibrary()
        let first = try await importOwned(using: library, from: bundledPDF)
        let second = try await importOwned(using: library, from: bundledPDF)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertNotEqual(first.url, second.url)

        try await library.remove(first)

        XCTAssertFalse(FileManager.default.fileExists(atPath: first.url.path))
        let remaining = try await ScoreLibrary().list()
        XCTAssertFalse(remaining.contains { $0.id == first.id })
        XCTAssertTrue(remaining.contains(second))
        XCTAssertEqual(try Data(contentsOf: second.url), original)
        XCTAssertEqual(try Data(contentsOf: bundledPDF), original)
    }

    func testMalformedAndTruncatedImportsLeaveSourcesAndPublishedLibraryUnchanged() async throws {
        let library = ScoreLibrary()
        let before = try await library.list()
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let bundledPDF = try scorePDF()
        let bundled = try Data(contentsOf: bundledPDF)
        let cases = [
            Data("PDF가 아닌 파일".utf8),
            Data("%PDF-1.7\n잘못된 문서\n%%EOF".utf8),
            Data(bundled.prefix(bundled.count / 2))
        ]

        for (index, bytes) in cases.enumerated() {
            let source = directory.appending(path: "손상-\(index).pdf")
            try bytes.write(to: source, options: .atomic)
            do {
                let unexpected = try await library.importPDF(from: source)
                addTeardownBlock { try await library.remove(unexpected) }
                XCTFail("손상된 PDF를 가져왔습니다: \(index)")
            } catch let error as ScoreLibraryError {
                switch error {
                case .invalidPDF: break
                default: XCTFail("예상하지 않은 오류: \(error.localizedDescription)")
                }
            }
            XCTAssertEqual(try Data(contentsOf: source), bytes)
        }
        let after = try await ScoreLibrary().list()
        XCTAssertEqual(after, before)
        XCTAssertEqual(try Data(contentsOf: bundledPDF), bundled)
    }

    func testInvalidEditsLeaveLastSavedMetadataAndPDFUnchanged() async throws {
        let library = ScoreLibrary()
        let score = try await importOwned(using: library)
        let metadataURL = score.url.deletingLastPathComponent().appending(path: "score.json")
        let metadata = try Data(contentsOf: metadataURL)
        let pdf = try Data(contentsOf: score.url)
        let count = score.slices.count
        let duplicate = ScoreSlice(page: 1)
        let cases: [[ScoreSlice]] = [
            [], [ScoreSlice(page: 0)], [ScoreSlice(page: count + 1)],
            [ScoreSlice(page: 1, top: -0.1)], [ScoreSlice(page: 1, top: .nan)],
            [ScoreSlice(page: 1, bottom: .infinity)], [ScoreSlice(page: 1, top: 1)],
            [ScoreSlice(page: 1, top: 0.6, bottom: 0.5)],
            [ScoreSlice(page: 1, bottom: 1.1)], [duplicate, duplicate]
        ]
        for slices in cases {
            var edited = score
            edited.slices = slices
            do {
                try await library.save(edited)
                XCTFail("유효하지 않은 편집이 저장되었습니다.")
            } catch let error as ScoreLibraryError {
                switch error {
                case .invalidSlices: break
                default: XCTFail("예상하지 않은 오류: \(error.localizedDescription)")
                }
            }
            XCTAssertEqual(try Data(contentsOf: metadataURL), metadata)
        }
        var untitled = score
        untitled.title = " \n "
        do {
            try await library.save(untitled)
            XCTFail("빈 제목이 저장되었습니다.")
        } catch let error as ScoreLibraryError {
            switch error {
            case .invalidTitle: break
            default: XCTFail("예상하지 않은 오류: \(error.localizedDescription)")
            }
        }
        let reopened = try await ScoreLibrary().list().first { $0.id == score.id }
        XCTAssertEqual(reopened, score)
        XCTAssertEqual(try Data(contentsOf: score.url), pdf)
    }

    func testCorruptedMetadataDoesNotHideHealthyScoresOrResetEdits() async throws {
        let library = ScoreLibrary()
        let score = try await importOwned(using: library)
        let healthy = try await importOwned(using: library)
        let metadataURL = score.url.deletingLastPathComponent().appending(path: "score.json")
        let original = try Data(contentsOf: metadataURL)
        addTeardownBlock { try original.write(to: metadataURL, options: .atomic) }
        let corrupt = Data("{\"id\":\"잘못된 식별자\"}".utf8)
        try corrupt.write(to: metadataURL, options: .atomic)

        let remaining = try await ScoreLibrary().list()
        XCTAssertFalse(remaining.contains { $0.id == score.id })
        XCTAssertTrue(remaining.contains(healthy))
        do {
            try await library.save(score)
            XCTFail("손상된 저장 정보를 덮어썼습니다.")
        } catch let error as ScoreLibraryError {
            switch error {
            case .invalidMetadata: break
            default: XCTFail("예상하지 않은 오류: \(error.localizedDescription)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: metadataURL), corrupt)
    }

    func testACoverLeavesTheMoreMenuItsOwnCorner() {
        let tile = CGRect(x: 0, y: 0, width: 173, height: 225)
        // The menu is 44 points square and sticks out 8 points on the right.
        let menu = CGRect(x: 137, y: 181, width: 44, height: 44)
        let open = CoverOpenArea(corner: CGSize(width: 44, height: 52)).path(in: tile)
        for point in [CGPoint(x: 1, y: 1), CGPoint(x: 172, y: 172), CGPoint(x: 1, y: 224), CGPoint(x: 128, y: 200)] {
            XCTAssertTrue(open.contains(point), "\(point)")
        }
        for point in [CGPoint(x: 130, y: 200), CGPoint(x: 172, y: 174), CGPoint(x: menu.minX, y: menu.minY), CGPoint(x: 172, y: 224)] {
            XCTAssertFalse(open.contains(point), "\(point)")
        }
        XCTAssertTrue(CoverOpenArea(corner: .zero).path(in: tile).contains(CGPoint(x: 172, y: 224)), "Choosing uses the whole tile")
    }

    func testScoresWithTheSameTitleAreToldApart() {
        let scores = [("Twin", 3), ("Other", 2), ("Twin", 1)].map { title, number in
            SavedScore(id: UUID(uuidString: "00000000-0000-4000-8000-00000000000\(number)")!, title: title, slices: [ScoreSlice(page: 1)])
        }
        // The app can read the same scores in another order. Each one keeps its number.
        for order in [scores, scores.reversed()] {
            XCTAssertEqual(scores.map { MyScores.name(of: $0, among: order) }, ["Twin (2/2)", "Other", "Twin (1/2)"])
        }
        XCTAssertEqual(MyScores.name(of: scores[0], among: [scores[0]]), "Twin")
    }
}
