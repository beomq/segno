import XCTest
@testable import TabTurn

final class ResponsiveLayoutTests: XCTestCase {
    private func layout(_ song: Song?, rows: [MusicPage] = [], size: CGSize,
                        _ options: LayoutOptions = LayoutOptions(), position: Int = 0) -> ReadingLayout {
        ReadingLayout.responsive(song: song, rows: rows, size: size, options: options, position: position)
    }

    /// Imported rows as `PDFLayout.pages(overlap: false)` returns them: one region each, id = order.
    private func importedRows(_ parts: [(page: Int, top: Double, bottom: Double, aspect: Double)]) -> [MusicPage] {
        parts.enumerated().map { index, part in
            var row = MusicPage(slice: ScoreSlice(page: part.page, top: part.top, bottom: part.bottom), index: index)
            row.regions = [ScoreRegion(page: part.page, top: part.top, bottom: part.bottom, aspect: part.aspect)]
            return row
        }
    }

    func testStartAtFullWidthKeepsBars9To12AboveBars13To20() {
        let size = CGSize(width: 1823, height: 1300)
        let pages = layout(.start, size: size).pages
        XCTAssertEqual(pages[0].id, 0)
        XCTAssertEqual(pages[0].visibleStart..<pages[0].visibleEnd, 0..<3)
        XCTAssertEqual(pages[0].label, "1–12마디")
        XCTAssertEqual(pages[1].id, 3)
        XCTAssertEqual(pages[1].visibleStart..<pages[1].visibleEnd, 2..<5)
        XCTAssertEqual(pages[1].lines.first?.bars, 9...12)
        XCTAssertEqual(pages[1].label, "13–20마디")
        for page in pages {
            XCTAssertEqual(page.widthFraction, 1)
            XCTAssertFalse(page.isOversized)
            XCTAssertLessThanOrEqual(page.canvasHeight(for: size.width), size.height)
        }
        // Greedy fill: one more line would not fit on the first two screens.
        for page in pages.prefix(2) {
            let taller = MusicPage(lines: Song.start.lines[page.visibleStart...page.visibleEnd])
            XCTAssertGreaterThan(taller.canvasHeight(for: size.width), size.height)
        }
        XCTAssertEqual(layout(.start, size: size, position: 4).index, 1)
    }

    func testRepeatedHorizonLinesKeepTheirOwnVisit() {
        let size = CGSize(width: 1823, height: 1300)
        let first = layout(.horizon, size: size, position: 5)
        let second = layout(.horizon, size: size, position: 11)
        XCTAssertNotEqual(first.index, second.index)
        XCTAssertEqual(first.current.lines[5].bars, 22...25)
        XCTAssertEqual(second.current.lines[11].bars, 22...25)
        XCTAssertTrue(second.current.id <= 11 && 11 < second.current.visibleEnd)
    }

    func testEveryOptionCoversThePerformanceOnceAndUsesTheLargestFittingScale() {
        let sizes = [CGSize(width: 1823, height: 1300), CGSize(width: 382, height: 644),
                     CGSize(width: 951, height: 669), CGSize(width: 669, height: 951),
                     CGSize(width: 380, height: 120)]
        for song in Song.allCases {
            for size in sizes {
                for percent in [40, 70, 100] {
                    for rowLimit in 0...6 {
                        for overlap in 0...2 {
                            for gap in [8, 16, 24] {
                                let options = LayoutOptions(percent: percent, rowLimit: rowLimit,
                                                            overlap: overlap, gap: gap)
                                let context = "\(song) \(size) \(options)"
                                let pages = layout(song, size: size, options).pages
                                XCTAssertEqual(pages.first?.id, 0, context)
                                XCTAssertEqual(pages.last?.visibleEnd, song.lines.count, context)
                                for (i, page) in pages.enumerated() {
                                    XCTAssertTrue(page.visibleStart <= page.id && page.id < page.visibleEnd, context)
                                    XCTAssertEqual(page.lines.indices, page.visibleStart..<page.visibleEnd, context)
                                    XCTAssertLessThanOrEqual(page.id - page.visibleStart, overlap, context)
                                    if i > 0 { XCTAssertEqual(page.id, pages[i - 1].visibleEnd, context) }
                                    if rowLimit > 0 {
                                        XCTAssertLessThanOrEqual(page.visibleEnd - page.visibleStart, rowLimit, context)
                                        XCTAssertEqual(page.widthFraction, pages[0].widthFraction, accuracy: 1e-9, context)
                                    } else {
                                        let requested = CGFloat(percent) / 100
                                        if i > 0 && overlap > 0 && page.lines.count > 1 {
                                            XCTAssertLessThan(page.visibleStart, page.id, context)
                                            let units = page.lines.reduce(CGFloat(gap)) {
                                                $0 + $1.y.upperBound - $1.y.lowerBound + CGFloat(gap)
                                            }
                                            let fit = size.height * 976 / (size.width * units)
                                            XCTAssertEqual(page.widthFraction, min(requested, fit), accuracy: 1e-9, context)
                                        } else {
                                            XCTAssertEqual(page.widthFraction, requested, accuracy: 1e-9, context)
                                        }
                                    }
                                    XCTAssertLessThanOrEqual(page.widthFraction, CGFloat(percent) / 100 + 1e-9, context)
                                    let canvas = page.canvasHeight(for: size.width)
                                    if page.isOversized {
                                        XCTAssertEqual(page.visibleStart, page.id, context)
                                        XCTAssertEqual(page.visibleEnd, page.id + 1, context)
                                        XCTAssertGreaterThan(canvas, size.height, context)
                                    } else {
                                        XCTAssertLessThanOrEqual(canvas, size.height + 0.001, context)
                                    }
                                }
                                guard percent == 100, gap == 16 else { continue }
                                for visit in song.lines.indices {
                                    let current = layout(song, size: size, options, position: visit).current
                                    XCTAssertTrue(current.id <= visit && visit < current.visibleEnd, context)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    func testRowLimitScalesEveryScreenIncludingTheLastToTheTallestWindow() {
        let size = CGSize(width: 951, height: 669)
        let pages = layout(.horizon, size: size, LayoutOptions(rowLimit: 4, overlap: 1)).pages
        XCTAssertTrue(pages.dropLast().allSatisfy { $0.visibleEnd - $0.visibleStart == 4 })
        XCTAssertLessThan(pages[0].widthFraction, 1)
        let tallest = pages.map { $0.canvasHeight(for: size.width) }.max() ?? 0
        XCTAssertEqual(tallest, size.height, accuracy: 0.001)
        XCTAssertFalse(pages.contains(where: \.isOversized))

        let roomy = layout(.horizon, size: CGSize(width: 1823, height: 1300),
                           LayoutOptions(percent: 70, rowLimit: 1)).pages
        XCTAssertEqual(roomy.map(\.id), Array(Song.horizon.lines.indices))
        XCTAssertTrue(roomy.allSatisfy { $0.widthFraction == 0.7 && $0.visibleStart == $0.id })
    }

    func testTinyWindowDropsRetainedLinesThenScrollsOneLine() {
        let size = CGSize(width: 976, height: 100)
        let pages = layout(.horizon, size: size, LayoutOptions(overlap: 2)).pages
        XCTAssertEqual(pages.map(\.id), Array(Song.horizon.lines.indices))
        for (page, line) in zip(pages, Song.horizon.lines) {
            XCTAssertTrue(page.isOversized)
            XCTAssertEqual(page.visibleStart, page.id)
            XCTAssertEqual(page.canvasHeight(for: size.width), line.y.upperBound - line.y.lowerBound + 32, accuracy: 0.001)
        }
    }

    func testImportedRowsFollowTheirOrderAndRegionHeights() {
        let rows = importedRows((0..<6).map { (page: $0 + 1, top: 0.0, bottom: 0.1, aspect: 1.4) })
        let size = CGSize(width: 1000, height: 500)
        let result = layout(nil, rows: rows, size: size, position: 4)
        let pages = result.pages
        XCTAssertEqual(pages.map(\.id), [0, 3, 5])
        XCTAssertEqual(pages.map(\.visibleStart), [0, 2, 4])
        XCTAssertEqual(pages.map(\.visibleEnd), [3, 5, 6])
        XCTAssertEqual(pages[1].slice?.id, rows[3].slice?.id)
        XCTAssertEqual(pages[1].sections.map { $0.map(\.page) }, [[3], [4], [5]])
        XCTAssertEqual(result.index, 1)
        XCTAssertEqual(pages[1].canvasHeight(for: 1000), 1000 * (0.42 + 4 * 16 / 976), accuracy: 0.001)
        XCTAssertEqual(layout(.start, rows: rows, size: size).pages.last?.visibleEnd, Song.start.lines.count)
    }

    func testRowsThatFitOnlyAloneDropRetainedRowsWithoutScrolling() {
        let rows = importedRows((0..<4).map { (page: $0 + 1, top: 0.0, bottom: 0.25, aspect: 1.2) })
        let pages = layout(nil, rows: rows, size: CGSize(width: 1000, height: 400), LayoutOptions(overlap: 2)).pages
        XCTAssertEqual(pages.map(\.id), [0, 1, 2, 3])
        XCTAssertTrue(pages.allSatisfy { $0.visibleStart == $0.id && !$0.isOversized })
    }

    func testAutoKeepsATallPreviousLineWhenTwoNewLinesFitAndRestoresWidth() throws {
        let rows = importedRows([0.47, 0.19, 0.19, 0.27, 0.30].enumerated().map {
            (page: $0.offset + 1, top: 0, bottom: $0.element, aspect: 1)
        })
        let size = CGSize(width: 1000, height: 600)
        let result = ReadingLayout.responsive(song: nil, rows: rows, size: size,
                                              options: LayoutOptions(), position: 2, fitTallRows: true)

        XCTAssertEqual(result.pages.map { $0.sections.flatMap { $0.map(\.page) } },
                       [[1], [1, 2], [2, 3], [3, 4], [5]])
        XCTAssertEqual(result.pages.map(\.id), [0, 1, 2, 3, 4])
        let reduced = try XCTUnwrap(result.pages.dropFirst().first)
        XCTAssertEqual(reduced.canvasHeight(for: size.width), size.height, accuracy: 0.001)
        XCTAssertFalse(reduced.isOversized)
        XCTAssertEqual(result.current.id, 2)
        XCTAssertEqual(result.current.widthFraction, 1)
    }

    func testLegacyPagesReportTheirRangeAndFixedPaper() {
        let legacy = ReadingLayout(song: .horizon, size: CGSize(width: 900, height: 390), position: 0, overlap: 1).pages
        let page = legacy[1]
        XCTAssertEqual(page.id, 2)
        XCTAssertEqual(page.visibleStart..<page.visibleEnd, 1..<5)
        XCTAssertEqual(page.widthFraction, 1)
        XCTAssertFalse(page.isOversized)
        XCTAssertEqual(page.canvasHeight(for: 900), 900 * page.paperHeight, accuracy: 0.001)
        let slice = MusicPage(slice: ScoreSlice(page: 1), index: 3)
        XCTAssertEqual(slice.visibleStart..<slice.visibleEnd, 3..<4)
    }

    @MainActor func testRowsUseTheRequestedWidthAndScaledGap() throws {
        let pdf = try XCTUnwrap(Song.horizon.document)
        let box = try XCTUnwrap(pdf.page(at: 1)).getBoxRect(.mediaBox)
        let size = CGSize(width: 976, height: 2000)
        for (percent, gap) in [(100, 8), (50, 24)] {
            let page = layout(.horizon, size: size, LayoutOptions(percent: percent, rowLimit: 2, overlap: 0, gap: gap)).pages[0]
            let fraction = CGFloat(percent) / 100
            XCTAssertEqual(page.widthFraction, fraction)
            var scales = [CGFloat](), clips = [CGRect]()
            let renderer = SheetRenderer { context, _ in
                scales.append(context.ctm.a)
                clips.append(context.boundingBoxOfClipPath.applying(context.ctm))
            }
            _ = try XCTUnwrap(renderer.image(document: pdf, content: .init(page), size: size, scale: 1))
            XCTAssertEqual(scales.count, 2)
            for scale in scales { XCTAssertEqual(scale, fraction * 1000 / box.width, accuracy: 0.0001) }
            let tops = clips.map { size.height - $0.maxY }
            let space = CGFloat(gap) * fraction
            XCTAssertEqual(tops[0], space, accuracy: 1)
            XCTAssertEqual(tops[1], space + 309 * fraction + space, accuracy: 1)
            if fraction < 1 { XCTAssertEqual(clips[0].minX, 488 - 500 * fraction, accuracy: 1) }
        }
    }

    @MainActor func testOversizedRowKeepsItsScaleOnTheScrollingCanvas() throws {
        let pdf = try XCTUnwrap(Song.horizon.document)
        let box = try XCTUnwrap(pdf.page(at: 1)).getBoxRect(.mediaBox)
        let page = layout(.horizon, size: CGSize(width: 976, height: 100)).pages[0]
        XCTAssertTrue(page.isOversized)
        var scales = [CGFloat]()
        let renderer = SheetRenderer { context, _ in scales.append(context.ctm.a) }
        let canvas = CGSize(width: 976, height: page.canvasHeight(for: 976))
        _ = try XCTUnwrap(renderer.image(document: pdf, content: .init(page), size: canvas, scale: 1))
        XCTAssertEqual(scales.first ?? 0, 1000 / box.width, accuracy: 0.0001)
    }

    @MainActor func testRepeatedLinesShareBitmapsAndMatchLegacyCropAndBeamCuts() throws {
        let pdf = try XCTUnwrap(Song.horizon.document)
        var draws = 0
        let renderer = SheetRenderer { context, page in
            draws += 1
            context.drawPDFPage(page)
        }
        let size = CGSize(width: 976, height: 2000)
        let pages = layout(.horizon, size: size, LayoutOptions(rowLimit: 2, overlap: 1)).pages
        let firstPass = try XCTUnwrap(pages.first { $0.visibleStart == 5 })
        let secondPass = try XCTUnwrap(pages.first { $0.visibleStart == 11 })
        XCTAssertEqual(firstPass.widthFraction, 1)
        XCTAssertEqual(SheetRenderer.Content(firstPass), SheetRenderer.Content(secondPass))
        let first = try XCTUnwrap(renderer.image(document: pdf, content: .init(firstPass), size: size, scale: 1))
        let second = try XCTUnwrap(renderer.image(document: pdf, content: .init(secondPass), size: size, scale: 1))
        XCTAssertTrue(first === second)
        XCTAssertEqual(draws, 2)

        // At full width and the default gap, the beam cuts match the fixed layout pixel for pixel.
        let legacy = try XCTUnwrap(SheetRenderer().image(document: pdf,
                         content: .init(MusicPage(lines: Song.horizon.lines[5...6])), size: size, scale: 1))
        XCTAssertEqual(first.dataProvider?.data as Data?, legacy.dataProvider?.data as Data?)

        var wider = LayoutOptions(rowLimit: 2, overlap: 1)
        wider.gap = 24
        let spaced = try XCTUnwrap(layout(.horizon, size: size, wider).pages.first { $0.visibleStart == 5 })
        XCTAssertNotEqual(SheetRenderer.Content(spaced), SheetRenderer.Content(firstPass))
    }

    @MainActor func testImportedRowsRenderCroppedRegionsWithGaps() throws {
        let pdf = try XCTUnwrap(Song.horizon.document)
        func aspect(_ page: Int) throws -> Double {
            let size = try XCTUnwrap(pdf.page(at: page)).visibleSize
            return Double(size.height / size.width)
        }
        let first = try aspect(1), second = try aspect(2)
        let rows = importedRows([(1, 0.1, 0.3, first), (2, 0.2, 0.4, second)])
        let size = CGSize(width: 976, height: 3000)
        let page = layout(nil, rows: rows, size: size, LayoutOptions(gap: 24)).pages[0]
        XCTAssertEqual(page.visibleEnd, 2)
        var clips = [CGRect]()
        let renderer = SheetRenderer { context, _ in
            clips.append(context.boundingBoxOfClipPath.applying(context.ctm))
        }
        _ = try XCTUnwrap(renderer.image(document: pdf, content: .init(page), size: size, scale: 1))
        XCTAssertEqual(clips.count, 2)
        let tops = clips.map { size.height - $0.maxY }
        XCTAssertEqual(tops[0], 24, accuracy: 1)
        XCTAssertEqual(tops[1], 24 + 976 * 0.2 * first + 24, accuracy: 1)
        XCTAssertEqual(clips[1].height, 976 * 0.2 * second, accuracy: 1)
    }

    func testResponsiveTurnsKeepThePlayingLineOnScreen() {
        for song in Song.allCases {
            let map = BeatMap(song: song)
            for size in [CGSize(width: 1823, height: 1300), CGSize(width: 382, height: 644), CGSize(width: 976, height: 100)] {
                for rowLimit in [0, 1, 3] {
                    for overlap in 0...2 {
                        let pages = layout(song, size: size, LayoutOptions(rowLimit: rowLimit, overlap: overlap)).pages
                        for early in 0...2 {
                            var options = TurnOptions(song: song)
                            options.earlyBars = early
                            let plan = TurnPlan(map: map, pages: pages, options: options)
                            let context = "\(song) \(size) limit=\(rowLimit) overlap=\(overlap) early=\(early)"
                            XCTAssertEqual(plan.pages.map(\.id), pages.map(\.id), context)
                            var shown = Set<Int>()
                            for beat in 0..<map.end {
                                let current = plan.layout(at: beat).current
                                XCTAssertTrue((current.visibleStart..<current.visibleEnd).contains(map.line(at: beat)),
                                              "\(context) beat=\(beat)")
                                shown.insert(plan.layout(at: beat).index)
                            }
                            // A screen is passed over only when every line it adds is one of rests.
                            for skipped in Set(pages.indices).subtracting(shown) {
                                guard skipped + 1 < pages.count else { XCTFail("\(context) last screen"); continue }
                                XCTAssertTrue(map.song.lines[pages[skipped].id..<pages[skipped + 1].id].allSatisfy(\.rests),
                                              "\(context) screen=\(skipped)")
                            }
                            for i in pages.indices {
                                XCTAssertEqual(plan.entryBeat(i), i == 0 ? 0 : map.starts[pages[i].id], context)
                            }
                        }
                    }
                }
            }
        }
    }

    func testEarlyTurnWithOneNewLineAndTwoRetainedLines() {
        let map = BeatMap(song: .horizon)
        let pages = layout(.horizon, size: CGSize(width: 976, height: 3000), LayoutOptions(rowLimit: 3, overlap: 2)).pages
        XCTAssertEqual(pages[1].id, 3)
        XCTAssertEqual(pages[1].visibleStart, 1)
        XCTAssertEqual(pages[2].id, 4)
        XCTAssertEqual(pages[2].visibleStart, 2)
        var options = TurnOptions(song: .horizon)
        options.overlap = 0 // Responsive pages decide what they retain.
        for early in 1...2 {
            options.earlyBars = early
            let plan = TurnPlan(map: map, pages: pages, options: options)
            for i in pages.indices.dropFirst() where !map.song.lines[pages[i].visibleStart..<pages[i].id].contains(where: \.rests) {
                let entry = map.starts[pages[i].id]
                let turn = map.downbeats[(map.downbeats.firstIndex(of: entry) ?? 0) - early]
                XCTAssertEqual(plan.layout(at: turn - 1).index, i - 1, "page \(i)")
                XCTAssertEqual(plan.layout(at: turn).index, i, "page \(i)")
            }
        }
        let plain = layout(.horizon, size: CGSize(width: 976, height: 3000), LayoutOptions(rowLimit: 3, overlap: 0)).pages
        options.earlyBars = 2
        let plan = TurnPlan(map: map, pages: plain, options: options)
        for i in plain.indices.dropFirst() {
            let entry = map.starts[plain[i].id]
            XCTAssertEqual(plan.layout(at: entry - 1).index, i - 1)
            XCTAssertEqual(plan.layout(at: entry).index, i)
        }
    }
}
