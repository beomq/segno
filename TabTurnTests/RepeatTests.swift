import CoreGraphics
import UIKit
import XCTest
@testable import TabTurn

final class RepeatTests: XCTestCase {
    private func renderedPDF(_ data: Data) throws -> CGPDFDocument {
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        return try XCTUnwrap(CGPDFDocument(provider))
    }

    @MainActor private func directionScore(_ labels: [String], markerY: CGFloat = 105,
                                           markerX: CGFloat = 291, pageNumbers: Bool = false,
                                           barX: CGFloat = 375) async throws -> SavedScore {
        let url = FileManager.default.temporaryDirectory.appending(path: "directions-\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 210))
        try renderer.writePDF(to: url) { context in
            for (index, label) in labels.enumerated() {
                context.beginPage()
                for index in 0..<5 {
                    context.cgContext.fill(CGRect(x: 22, y: 80 + 6 * index, width: 356, height: 1))
                }
                context.cgContext.fill(CGRect(x: barX, y: 80, width: 1, height: 25))
                (label as NSString).draw(at: CGPoint(x: markerX, y: markerY),
                                         withAttributes: [.font: UIFont.systemFont(ofSize: 10)])
                if pageNumbers {
                    ("\(index + 1)/\(labels.count)" as NSString).draw(at: CGPoint(x: 350, y: 191),
                                                                    withAttributes: [.font: UIFont.systemFont(ofSize: 10)])
                }
            }
        }
        let score = try await ScoreLibrary.shared.importPDF(from: url)
        addTeardownBlock { try await ScoreLibrary.shared.remove(score) }
        return score
    }

    @MainActor func testPrintedTempoAndMeterAreMetadataNotPlaybackPermission() async throws {
        for (header, seconds) in [("4/4  BPM 120", 2.0), ("90 BPM  3/4", 2.0), ("2/4  ♩ = 80", 1.5)] {
            let score = try await directionScore([header, ""], markerY: 54, markerX: 38)
            XCTAssertEqual(score.rowSlices?.map(\.estimatedMeasures), [1, 1], header)
            let session = BackingSession(score: score)
            defer { session.disconnect() }
            try session.select(BackingTrack(name: header, source: .youtube("M7lc1UVf-VE")))
            session.configure(entries: [0, 1], retained: [0, 0], responsive: true)
            XCTAssertTrue(session.hasPrintedTempo, header)
            XCTAssertEqual(score.printedTempo?.secondsPerMeasure, seconds, header)
            session.update(time: 2 + seconds, length: 60, running: true)
            XCTAssertTrue(try session.store.load().isEmpty)
            XCTAssertNil(session.active?.rowTiming)
            XCTAssertEqual(session.page, 0)
        }
    }

    @MainActor func testMRUsesAStandaloneMeterAndAvoidsUnsupportedOrChangingMeters() async throws {
        let waltz = try await directionScore(["3/4", "", "", "", "", ""], markerY: 54, markerX: 38, pageNumbers: true)
        XCTAssertNil(waltz.printedTempo)
        XCTAssertEqual(waltz.printedMeter, .quarter(3))
        XCTAssertEqual(waltz.rowSlices?.map(\.estimatedMeasures), [1, 1, 1, 1, 1, 1])
        XCTAssertEqual(waltz.rowSlices?.first?.top, 0)
        XCTAssertEqual(waltz.rowSlices?.first?.bottom, 1)
        XCTAssertFalse(BackingSession(score: waltz).hasPrintedTempo)
        XCTAssertEqual(AudioMatch.candidates(for: waltz).map(\.count), [18])
        let copy = try await ScoreLibrary.shared.importPDF(from: waltz.url, copyOf: waltz)
        addTeardownBlock { try await ScoreLibrary.shared.remove(copy) }
        XCTAssertEqual(AudioMatch.candidates(for: copy).map(\.count), [18])
        for labels in [["6/8", "", "", ""], ["90 BPM 6/8", "", "", ""], ["4/4", "", "3/4", ""]] {
            let score = try await directionScore(labels, markerY: 54, markerX: 38)
            XCTAssertEqual(score.printedMeter, .unsupported)
            XCTAssertTrue(AudioMatch.candidates(for: score).isEmpty)
        }
    }

    func testLargeNonMusicRegionsOrUncertainSystemsAreNotCollapsedForTiming() {
        var rows = [ScoreSlice(page: 1, top: 0, bottom: 0.33),
                    ScoreSlice(page: 1, top: 0.33, bottom: 0.7),
                    ScoreSlice(page: 1, top: 0.7, bottom: 1)]
        let margin = RowSigns(isPageMargin: true)
        let signs = [margin, RowSigns(signs: [.bar], hasCompleteSystem: false), margin]
        XCTAssertEqual(PDFLayout.played(rows, signs: signs, joinMargins: true).count, 3)
        rows[0].bottom = 0.4
        rows[1].top = 0.4
        let complete = [margin, RowSigns(signs: [.bar], hasCompleteSystem: true), margin]
        XCTAssertEqual(PDFLayout.played(rows, signs: complete, joinMargins: true).count, 3)
    }

    @MainActor func testIncompleteAmbiguousChangingOrFooterTempoKeepsTheFirstLineOption() async throws {
        let heading = "4/4  BPM 120"
        for labels in [["4/4", ""], ["BPM 120", ""], ["4/4  = 120", ""], ["6/8  BPM 120", ""],
                       ["4/4  BPM 120-130", ""], ["4/4  BPM 0", ""], [heading, "rit."],
                       [heading, "BPM 90"], [heading, "3/4"], ["", heading]] {
            let score = try await directionScore(labels, markerY: 54, markerX: 38)
            XCTAssertFalse(BackingSession(score: score).hasPrintedTempo, "\(labels)")
        }
        let footer = try await directionScore([heading, ""], markerY: 180, markerX: 38)
        XCTAssertFalse(BackingSession(score: footer).hasPrintedTempo)
    }

    @MainActor func testPageFractionsNeverProvideOrCancelAMusicalMeter() async throws {
        let numbered = try await directionScore(["4/4 BPM 104", "", "", ""], markerY: 48,
                                                markerX: 32, pageNumbers: true)
        XCTAssertEqual(numbered.printedTempo, PrintedTempo(bpm: 104, beatsPerMeasure: 4))
        let ambiguous = try await directionScore(["BPM 104", "", "", ""], markerY: 48,
                                                 markerX: 32, pageNumbers: true)
        XCTAssertNil(ambiguous.printedTempo)
        let unclosed = try await directionScore(["4/4 BPM 104", ""], markerY: 48, markerX: 32, barX: 201)
        XCTAssertEqual(unclosed.rowSlices?.map(\.page), [1, 2], "제목만 따로 연주하는 줄로 만들지 않는다")
        XCTAssertNil(unclosed.rowSlices?.last?.estimatedMeasures, "중간 기둥만 있으면 마디 수를 확정할 수 없다")
        XCTAssertFalse(BackingSession(score: unclosed).hasPrintedTempo)
    }

    @MainActor func testRescanCanRecoverOpeningTempoWithoutChangingAnOldScoresOrder() async throws {
        let score = try await directionScore(["4/4 BPM 104", ""], markerY: 48, markerX: 32)
        let copy = try await ScoreLibrary.shared.importPDF(from: score.url, copyOf: score)
        addTeardownBlock { try await ScoreLibrary.shared.remove(copy) }
        XCTAssertEqual(copy.printedTempo, PrintedTempo(bpm: 104, beatsPerMeasure: 4))
        var old = copy
        old.printedTempo = nil
        old.rowSlices = try XCTUnwrap(copy.rowSlices).map { var row = $0; row.estimatedMeasures = nil; return row }
        let draft = ArrangementDraft(old)
        _ = try await draft.readSigns { try await ScoreLibrary.shared.signs(of: $0, in: $1) }
        XCTAssertEqual(draft.edited.printedTempo, copy.printedTempo)
        XCTAssertEqual(draft.slices.map(\.id), old.rowSlices?.map(\.id))
        XCTAssertTrue(BackingSession(score: draft.edited).hasPrintedTempo)
        draft.undo()
        XCTAssertEqual(draft.edited, old)
        draft.redo()
        XCTAssertEqual(draft.edited, copy)
    }

    @MainActor func testDaCapoAlFineReturnsOnceOnImportAndManualRescan() async throws {
        let score = try await directionScore(["", "Fine.", "", "D.C. al Fine"])
        let rows = try XCTUnwrap(score.rowSlices)
        XCTAssertEqual(rows.map(\.page), [1, 2, 3, 4, 1, 2])
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
        let draft = ArrangementDraft(score)
        draft.duplicate()
        let manual = draft.slices
        let count = try await draft.readSigns { printed, source in
            try await ScoreLibrary.shared.signs(of: printed, in: source)
        }
        XCTAssertEqual(count, 1)
        XCTAssertEqual(draft.slices.map(\.page), [1, 2, 3, 4, 1, 2])
        draft.undo()
        XCTAssertEqual(draft.slices, manual)
    }

    @MainActor func testExplicitDaCapoAndAbbreviatedFine() async throws {
        for (labels, expected) in [(["Fin.", "", "D. C."], [1, 2, 3, 1]),
                                   (["", "Fine", "Da Capo al Fine."], [1, 2, 3, 1, 2]),
                                   (["", "", "D.C."], [1, 2, 3, 1, 2, 3])] {
            let score = try await directionScore(labels)
            XCTAssertEqual(score.rowSlices?.map(\.page), expected, "\(labels)")
        }
    }

    @MainActor func testDalSegnoAlCodaJumpsOnceThenPlaysTheCoda() async throws {
        for labels in [["", "Segno", "C To Coda", "", "F Fm/Ab D.S. al Coda", "", "Coda", ""],
                       ["", "Segno", "C To Coda", "", "F F m/Ab D.S. al Coda", "", "Coda", ""],
                       ["", "Segno", "To Coda", "", "Dal Segno al Coda", "", "Coda", ""]] {
            let score = try await directionScore(labels, markerY: 55, markerX: 135)
            let played = try XCTUnwrap(score.rowSlices)
            XCTAssertEqual(played.map(\.page), [1, 2, 3, 4, 5, 2, 3, 7, 8])
            XCTAssertEqual(Set(played.map(\.id)).count, played.count)
            // Page 6 is absent from the playing order. Scanning again must
            // still verify that page and preserve the jump.
            let draft = ArrangementDraft(score)
            let count = try await draft.readSigns { rows, source in
                try await ScoreLibrary.shared.signs(of: rows, in: source)
            }
            XCTAssertEqual(count, 1)
            XCTAssertEqual(draft.slices.map(\.regions), played.map(\.regions))
            XCTAssertNil(draft.slices[4].estimatedMeasures)
        }
    }

    @MainActor func testCodaOnJumpLineIsShownAgainOnRescan() async throws {
        let score = try await directionScore(["Segno", "To Coda", "", "D.S. al Coda Coda", ""],
                                             markerY: 55, markerX: 135)
        let draft = ArrangementDraft(score)
        let expected = [1, 2, 3, 4, 1, 2, 4, 5]
        XCTAssertEqual(draft.slices.map(\.page), expected)
        XCTAssertNil(AutomaticTiming.measures(in: score), "A partial line cannot be timed as a full line")
        draft.duplicate()
        let before = draft.slices
        let found = try await draft.readSigns { printed, source in
            try await ScoreLibrary.shared.signs(of: printed, in: source)
        }
        XCTAssertEqual(found, 1)
        XCTAssertEqual(draft.slices.map(\.page), expected)
        draft.undo()
        XCTAssertEqual(draft.slices, before)
        var printed = (1...5).map { ScoreSlice(page: $0) }
        printed[2].bottom = 0.2
        let missing = try await ScoreLibrary.shared.signs(of: printed, in: score)
        XCTAssertTrue(missing.allSatisfy { $0.returnPass == nil })
    }

    func testDalSegnoReturnSkipsFirstEndingAndTakesSecondEnding() {
        let printed = [RowSigns(signs: [.start, .bar]), RowSigns(signs: [.ending, .bar]),
                       RowSigns(signs: [.end]), RowSigns(signs: [.ending, .bar]), RowSigns(),
                       RowSigns(returnPass: 0...4, resumeAtCoda: 6), RowSigns()]
        XCTAssertEqual(RepeatOrder.rows(printed), [0, 1, 2, 0, 3, 4, 5, 0, 3, 4, 6])
    }

    func testDalSegnoAfterVoltaReturnsOnlyOnceAndAllowsLaterRepeats() {
        let printed = [RowSigns(), RowSigns(signs: [.start, .bar]),
                       RowSigns(signs: [.bar, .ending, .bar]), RowSigns(signs: [.end, .ending, .bar]),
                       RowSigns(returnPass: 1...2, resumeAtCoda: 4),
                       RowSigns(signs: [.start, .bar]), RowSigns(signs: [.end])]
        XCTAssertEqual(RepeatOrder.rows(printed), [0, 1, 2, 3, 1, 2, 3, 4, 1, 2, 4, 5, 6, 5, 6])
        for invalid in [-1, 0, 2, 5] {
            let damaged = [RowSigns(), RowSigns(), RowSigns(), RowSigns(returnPass: 0...1, resumeAtCoda: invalid)]
            XCTAssertEqual(RepeatOrder.rows(damaged), [0, 1, 2, 3])
        }
    }

    @MainActor func testDalSegnoDoesNotGuessIncompleteOrConflictingRoutes() async throws {
        for labels in [["", "To Coda", "D.S. al Coda", "Coda"],
                       ["Segno", "", "D.S. al Coda", "Coda"],
                       ["Segno", "To Coda", "D.S. al Coda", ""],
                       ["Segno", "To Coda", "<D.S. time>", "Coda"],
                       ["Segno", "To Coda", "D.S. al Coda", "Coda", "Coda"],
                       ["To Coda", "Segno", "D.S. al Coda", "Coda"],
                       ["Segno", "To Coda", "Coda", "D.S. al Coda"],
                       ["Segno", "To Coda", "D.S. al Coda", "Coda", "Fine"],
                       ["50%", "To Coda", "D.S. al Coda", "Coda"],
                       ["%", "To Coda", "D.S. al Coda", "Coda"],
                       ["Segno", "To Coda", "try D.S. al Coda", "Coda"]] {
            let score = try await directionScore(labels, markerY: 55, markerX: 135)
            XCTAssertEqual(score.rowSlices?.map(\.page), Array(1...labels.count), "\(labels)")
        }
    }

    @MainActor func testUnclearTextDoesNotCreateAJump() async throws {
        for labels in [["Fine.", "", ""], ["", "", "D.C. al Fine"], ["Fine.", "Fine.", "D.C. al Fine"],
                       ["Fine.", "D.C.", ""], ["Fine.", "D.C.", "D.C."], ["", "", "D.C. al Coda"],
                       ["Fine", "", "D.S. al Fine"], ["Fine.", "", "in D.C."], ["Fine.", "", "D.C. con rep."],
                       ["Fine art", "", "D.C. al Fine"], ["", "D.S.", "D.C."], ["", "Fine", "DC"]] {
            let score = try await directionScore(labels)
            XCTAssertEqual(score.rowSlices?.map(\.page), [1, 2, 3], "\(labels)")
        }
        let title = try await directionScore(["Fine.", "", "D.C. al Fine"], markerY: 6)
        XCTAssertEqual(Set(try XCTUnwrap(title.rowSlices).map(\.regions)).count, title.rowSlices?.count)
    }

    func testDaCapoDoesNotExpandRepeatsOnReturnOrFollowItself() {
        let printed = [RowSigns(signs: [.start]), RowSigns(signs: [.end]), RowSigns(),
                       RowSigns(returnPass: 0...1), RowSigns()]
        XCTAssertEqual(RepeatOrder.rows(printed), [0, 1, 0, 1, 2, 3, 0, 1])
        XCTAssertEqual(RepeatOrder.rows([RowSigns(), RowSigns(returnPass: 0...1)]), [0, 1, 0, 1])
        for invalid in [-1...0, 1...3] {
            XCTAssertEqual(RepeatOrder.rows([RowSigns(), RowSigns(returnPass: invalid), RowSigns()]), [0, 1, 2])
        }
    }

    @MainActor func testDaCapoRequiresTheWholePrintedPassInOrder() async throws {
        let score = try await directionScore(["", "Fine.", "", "D.C. al Fine"])
        var rows = Array(try XCTUnwrap(score.rowSlices).prefix(4))
        rows[0].bottom = 0.2  // The opening staff has been cropped out.
        let cropped = try await ScoreLibrary.shared.signs(of: rows, in: score)
        XCTAssertTrue(cropped.allSatisfy { $0.returnPass == nil })
        rows[0].bottom = 1
        rows.insert(ScoreSlice(page: 1, top: 0.2, bottom: 0.8), at: 1)
        let duplicated = try await ScoreLibrary.shared.signs(of: rows, in: score)
        XCTAssertTrue(duplicated.allSatisfy { $0.returnPass == nil })
    }

    func testUncertainBarGetsSixViewsWithCorrectOrientationAndNoEdgeWrap() throws {
        let side = SignReader.side
        var patch = [Float](repeating: 0, count: side * side)
        patch[0] = 1
        patch[side + 2] = 0.5
        var views: [[Float]] = []
        let start: [Float] = [0.03, 0.20, 0.65, 0.10, 0.02]
        let reading = try SignReader.reviewed(patch) { input in
            views.append(input)
            return views.count == 2 ? [0.03, 0.20, 0.10, 0.65, 0.02] : start
        }
        XCTAssertEqual(views.count, 6)
        guard views.count == 6 else { return }
        XCTAssertEqual(views[0], patch)
        XCTAssertEqual(views.map { $0.firstIndex(of: 0.5) },
                       [side + 2, 2 * side - 3, side + 1, side + 3, 2, 2 * side + 2])
        XCTAssertEqual(views.map { $0.firstIndex(of: 1) }, [0, side - 1, nil, 1, nil, side])
        for (value, expected) in zip(reading.scores, start) { XCTAssertEqual(value, expected, accuracy: 0.00001) }
        XCTAssertTrue(reading.agrees)
        var calls = 0
        _ = try SignReader.reviewed(patch) { _ in calls += 1; return [0, 0.85, 0, 0.15, 0] }
        XCTAssertEqual(calls, 1)
        XCTAssertThrowsError(try SignReader.reviewed(patch) { _ in
            calls += 1
            if calls == 3 { throw CancellationError() }
            return start
        }) { XCTAssertTrue($0 is CancellationError) }
    }

    func testUnpairedReturnNeedsAgreementButClearImplicitRepeatIsValid() throws {
        var count = 0
        let patch = [Float](repeating: 0, count: SignReader.side * SignReader.side)
        let shaky = try SignReader.reviewed(patch) { _ in
            count += 1
            if count == 1 { return [0, 0.2, 0, 0.8, 0] }
            if count == 2 { return [0, 0.2, 0.8, 0, 0] }
            return [0, 0.6, 0, 0.4, 0]
        }
        XCTAssertGreaterThan(shaky.scores[3], 0.5)
        XCTAssertFalse(shaky.agrees)
        var context = RepeatContext()
        XCTAssertEqual(context.classify([shaky]), .bar)
        XCTAssertEqual(context.classify([.init(scores: [0, 0, 0, 1, 0])]), .end)
        XCTAssertEqual(context.classify([.init(scores: [0, 0, 1, 0, 0])]), .start)
        XCTAssertEqual(context.classify([shaky]), .end)
        XCTAssertEqual(context.classify([shaky]), .bar)
        XCTAssertEqual(context.classify([.init(scores: [0, 0, 0, 0, 1])]), .both)
        XCTAssertEqual(context.classify([shaky]), .end)
        XCTAssertEqual(context.classify([.init(scores: [1, 0, 0, 0, 0])]), nil)
        XCTAssertEqual(context.classify([.init(scores: [0, 0, 0, 1, 0]), .init(scores: [0, 0.9, 0, 0.1, 0])]), .end)
    }

    @MainActor func testDotsBeforeTheLeftEdgeCannotCloseMusicOnThatLine() throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 1000, height: 155)).pdfData { pdf in
            for (x, start) in [(30.0, true), (30.0, false), (800.0, false)] {
                pdf.beginPage()
                let ink = pdf.cgContext
                for line in 0..<5 {
                    ink.fill(CGRect(x: 30, y: 42 + 10 * line, width: 940, height: 1))
                }
                ink.fill(CGRect(x: x, y: 42, width: start ? 5 : 1.5, height: 41))
                ink.fill(CGRect(x: x + (start ? 8 : 4.5), y: 42, width: start ? 1.5 : 5, height: 41))
                for y in [57.5, 67.5] {
                    ink.fillEllipse(in: CGRect(x: x + (start ? 11 : -6), y: y - 2, width: 4, height: 4))
                }
            }
        }
        let doc = try renderedPDF(data)
        let printed = (1...3).map { ScoreSlice(page: $0) }
        let found = try ScoreScan.read(printed, in: doc)
        XCTAssertEqual(found.map { $0.signs.filter { $0 != .bar } }, [[.start], [], [.end]])
        XCTAssertEqual(RepeatOrder.rows(found), [0, 1, 2, 0, 1, 2])
    }

    @MainActor func testStemBesideARepeatDoesNotReadThePreviousBarTwice() throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 1000, height: 190)).pdfData { pdf in
            pdf.beginPage()
            let ink = pdf.cgContext
            ink.fill(CGRect(x: 30, y: 25, width: 1, height: 126))
            for top in [25.0, 110] {
                for line in 0..<5 {
                    ink.fill(CGRect(x: 30, y: top + Double(line * 10), width: 940, height: 1))
                }
                // There is a stem just under one space after the closing bar.
                ink.fill(CGRect(x: 300, y: top, width: 1.5, height: 41))
                ink.fill(CGRect(x: 304.5, y: top, width: 5, height: 41))
                ink.fill(CGRect(x: 318.5, y: top - 3, width: 1, height: 47))
                // The next opening bar belongs to a separate repeated passage.
                ink.fill(CGRect(x: 342, y: top, width: 5, height: 41))
                ink.fill(CGRect(x: 350, y: top, width: 1.5, height: 41))
                for y in [top + 15.5, top + 25.5] {
                    for x in [294.0, 353.5] {
                        ink.fillEllipse(in: CGRect(x: x, y: y - 2, width: 4, height: 4))
                    }
                }
            }
        }
        let document = try renderedPDF(data)
        let rows = try ScoreScan.read([ScoreSlice(page: 1)], in: document)
        XCTAssertEqual(rows.first?.signs.filter { $0 != .bar }, [.end, .start])
    }

    @MainActor func testThreeDotRepeatsAndTwoHeavyStrokes() throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 1100, height: 200)).pdfData { pdf in
            pdf.beginPage()
            let ink = pdf.cgContext
            for line in 0..<4 {
                ink.fill(CGRect(x: 30, y: CGFloat(30 + line * 10), width: 1040, height: 1.3))
            }
            for x in [108.0, 850] {
                let starts = x < 200
                ink.fill(CGRect(x: x, y: 30, width: starts ? 5 : 1.6, height: 31))
                ink.fill(CGRect(x: x + (starts ? 9 : 5.6), y: 30, width: starts ? 1.6 : 5, height: 31))
                for y in [35.5, 45.5, 55.5] {
                    ink.fillEllipse(in: CGRect(x: x + (starts ? 12.2 : -5.6), y: y - 2, width: 4, height: 4))
                }
            }
            for line in 0..<5 {
                ink.fill(CGRect(x: 30, y: CGFloat(120 + line * 9), width: 1040, height: 1.3))
            }
            for x in [300.0, 600] {
                ink.fill(CGRect(x: x, y: 120, width: 6.5, height: 37))
                ink.fill(CGRect(x: x + 8, y: 120, width: 6.5, height: 37))
                if x == 300 {
                    for side in [x - 6.5, x + 16.5] {
                        for y in [134.0, 143] {
                            ink.fillEllipse(in: CGRect(x: side, y: y - 2.2, width: 4.4, height: 4.4))
                        }
                    }
                }
            }
        }
        let document = try renderedPDF(data)
        let rows = try ScoreScan.read([ScoreSlice(page: 1)], in: document)
        XCTAssertEqual(rows.first?.signs, [.start, .end, .both, .bar])
    }

    @MainActor func testSmallDotsOnSixStringTabDistinguishStartEndAndOrdinaryBars() throws {
        // The strings are farther apart than the staff spaces the music font uses
        // for stroke widths and dot size. One dot alone must not create a repeat.
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 1100, height: 140)).pdfData { pdf in
            pdf.beginPage()
            let ink = pdf.cgContext
            ink.setFillColor(gray: 0.64, alpha: 1)
            for line in 0..<6 {
                ink.fill(CGRect(x: 35, y: CGFloat(14 + line * 13), width: 1030, height: 1.2))
            }
            ink.setFillColor(gray: 0.12, alpha: 1)
            for x in [35.0, 360, 700, 1055] {
                let starts = x < 700
                ink.fill(CGRect(x: x, y: 14, width: starts ? 4.5 : 1.44, height: 66))
                ink.fill(CGRect(x: x + (starts ? 8.1 : 5.04), y: 14, width: starts ? 1.44 : 4.5, height: 66))
                for y in [34, 60] where x == 35 || x == 1055 || (x == 360 && y == 34) {
                    ink.fillEllipse(in: CGRect(x: x + (starts ? 11 : -5), y: Double(y) - 1.8, width: 3.6, height: 3.6))
                }
            }
        }
        let document = try renderedPDF(data)
        let rows = try ScoreScan.read([ScoreSlice(page: 1)], in: document)
        XCTAssertEqual(rows.first?.signs, [.start, .bar, .bar, .end])
    }

    @MainActor func testFaintStaffRulesPreserveDarkBarlinesWithoutInventingNotes() throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 160)).pdfData { pdf in
            pdf.beginPage()
            let ink = pdf.cgContext
            ink.setFillColor(gray: 0.73, alpha: 1)
            for line in 0..<6 {
                ink.fill(CGRect(x: 20, y: CGFloat(40 + line * 6), width: 360, height: 0.6))
            }
            ink.setFillColor(gray: 0, alpha: 1)
            ink.fill(CGRect(x: 200, y: 40, width: 0.9, height: 31))
        }
        let document = try renderedPDF(data)
        let rows = try ScoreScan.read([ScoreSlice(page: 1)], in: document)
        XCTAssertEqual(rows, [RowSigns(signs: [.bar], rests: true)])
    }

    @MainActor func testShortFaintStaffAndPaleOuterRuleDoNotTurnABeamIntoAString() throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 320)).pdfData { pdf in
            pdf.beginPage()
            let ink = pdf.cgContext
            func line(y: Int, width: Int, gray: CGFloat) {
                ink.setFillColor(gray: gray, alpha: 1)
                ink.fill(CGRect(x: 20, y: CGFloat(y), width: CGFloat(width), height: 0.6))
            }
            // A partly faded five-line staff, then four strings with a shorter
            // horizontal stroke below, then a final system under half a page wide.
            for i in 0..<5 { line(y: 40 + i * 6, width: 360, gray: i == 0 ? 0.73 : 0.1) }
            for i in 0..<4 { line(y: 130 + i * 6, width: 360, gray: 0.1) }
            line(y: 154, width: 180, gray: 0.1)
            for i in 0..<6 { line(y: 220 + i * 6, width: 180, gray: 0.73) }
        }
        let document = try renderedPDF(data)
        let scan = try XCTUnwrap(PageScan(try XCTUnwrap(document.page(at: 1))))
        XCTAssertEqual(scan.systems.map { $0.map { $0.lines.count } }, [[5], [4], [6]])
    }

    @MainActor func testBeamsDoNotShortenARepeatButThinVoltaBracketsDo() throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 160)).pdfData { pdf in
            for thickness in [3.0, 0.8] {
                pdf.beginPage()
                let ink = pdf.cgContext
                for line in 0..<5 {
                    ink.fill(CGRect(x: 20, y: 80 + line * 6, width: 360, height: 1))
                }
                // Both strokes have a long drop at the left. The beam stays thick
                // even when the scanner reaches its bottommost row of pixels.
                ink.fill(CGRect(x: 80, y: 60, width: 110, height: thickness))
                ink.fill(CGRect(x: 80, y: 60, width: 1, height: 14))
                ink.fill(CGRect(x: 104, y: 60, width: 1, height: 14))
            }
        }
        let document = try renderedPDF(data)
        let middle = try ScoreScan.read([ScoreSlice(page: 1), ScoreSlice(page: 2)], in: document)
        XCTAssertEqual(middle.map(\.signs), [[], [.ending]])
        func play(_ row: RowSigns) -> [Int] {
            RepeatOrder.rows([RowSigns(signs: [.start]), row, RowSigns(signs: [.end])])
        }
        XCTAssertEqual(play(middle[0]), [0, 1, 2, 0, 1, 2])
        XCTAssertEqual(play(middle[1]), [0, 1, 2, 0])
    }

    func testRepeatsPlayTwiceAndTheFirstEndingIsLeftOutOnTheWayBack() {
        func order(_ rows: [[RowSigns.Sign]]) -> [Int] { RepeatOrder.rows(rows.map { RowSigns(signs: $0) }) }
        let bars: [RowSigns.Sign] = [.bar, .bar, .bar, .bar]
        XCTAssertEqual(order([bars, bars]), [0, 1])
        XCTAssertEqual(order([bars, [.start, .bar, .bar, .bar, .bar], bars, [.ending, .bar, .bar, .bar, .bar],
                              [.bar, .bar, .bar, .end], [.ending, .bar, .bar, .bar]]),
                       [0, 1, 2, 3, 4, 1, 2, 5], "the bracket after the closing sign is the second ending")
        XCTAssertEqual(order([bars, [.bar, .ending, .bar, .end], bars]), [0, 1, 0, 1, 2],
                       "without an opening sign the repeat returns to the top; a bracket inside a row keeps the row")
        XCTAssertEqual(order([[.bar, .start, .bar], bars, [.bar, .end, .bar, .bar], bars]), [0, 1, 2, 0, 1, 2, 3])
        XCTAssertEqual(order([[.start, .bar, .bar], [.bar, .both], [.bar, .bar], [.bar, .end], bars]),
                       [0, 1, 0, 1, 2, 3, 2, 3, 4])
        XCTAssertEqual(order([bars, [.start, .bar, .end, .bar], bars]), [0, 1, 2], "a repeat inside one row stays on it")
    }

    /// Both purchased editions, split and read as if the app had never seen them.
    func testUnknownEditionsReadLikeTheHandWrittenArrangements() throws {
        for song in Song.allCases {
            let document = try XCTUnwrap(song.document)
            let pages = 1...document.numberOfPages
            let paper = try pages.map { PageGeometry(try XCTUnwrap(document.page(at: $0))) }
            let printed = PDFLayout.suggestedRows(pages.map { ScoreSlice(page: $0) }, paper: paper)
            let signs = try ScoreScan.read(printed, in: document)
            let played = PDFLayout.played(printed, signs: signs, joinMargins: true)
            XCTAssertEqual(played.map(\.estimatedMeasures), song.lines.map { Optional($0.bars.count) },
                           "마디 수를 확인하지 못한 줄 \(played.filter { $0.estimatedMeasures == nil })")
            for page in pages {
                let parts = played.filter { $0.page == page }
                XCTAssertEqual(parts.map(\.top).min(), 0)
                XCTAssertEqual(parts.map(\.bottom).max(), 1)
            }
            var listed = Set<ClosedRange<Int>>()
            let lines = song.lines.filter { listed.insert($0.bars).inserted }
            let byRow = played.map { row in
                lines.filter { line in
                    let middle = Double(line.y.lowerBound + line.y.upperBound) / 2000 / paper[row.page - 1].aspect
                    return line.sourcePage == row.page && row.top <= middle && middle < row.bottom
                }.map { Staff($0.sourcePage, $0.bars, $0.y, rests: row.rests == true) }
            }
            XCTAssertTrue(byRow.allSatisfy { $0.count <= 1 }, "\(song) should show each system on a separate card")
            let found = byRow.flatMap { $0 }
            XCTAssertEqual(found.map(\.bars), song.lines.map(\.bars), "\(song) order")
            XCTAssertEqual(found.map(\.rests), song.lines.map(\.rests), "\(song) resting rows")
        }
    }

    func testImportingAnUnknownFileWritesItsRepeatIntoThePlayingOrder() async throws {
        let file = URL.temporaryDirectory.appending(path: "다른 판본-\(UUID().uuidString).pdf")
        try (Data(contentsOf: Song.horizon.fixtureURL) + Data("\n% another edition\n%%EOF\n".utf8)).write(to: file)
        addTeardownBlock { try FileManager.default.removeItem(at: file) }
        let score = try await ScoreLibrary.shared.importPDF(from: file)
        addTeardownBlock { try await ScoreLibrary.shared.remove(score) }
        XCTAssertNil(score.arrangement)
        let rows = try XCTUnwrap(score.rowSlices)
        let again = try XCTUnwrap(rows.indices.first { index in rows[..<index].contains { $0.regions == rows[index].regions } })
        XCTAssertEqual(rows.count - Set(rows.map(\.regions)).count, 2, "bars 22-25 and 26-29 each need a card")
        XCTAssertEqual(rows[again...].prefix(2).map(\.regions), rows.filter { $0.page == 2 }.prefix(2).map(\.regions))
        XCTAssertEqual(rows[again - 1].regions, rows.first { $0.page == 3 }?.regions)
        XCTAssertEqual(rows[again...].dropFirst(2).first?.regions, rows.filter { $0.page == 3 }.dropFirst().first?.regions)
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
        let reloaded = try await ScoreLibrary.shared.list().first { $0.id == score.id }
        XCTAssertEqual(reloaded?.rowSlices, rows)
    }

    @MainActor func testCopyOfHorizonFindsItsRepeatAndStartKeepsItsOrder() async throws {
        for (song, repeats) in [(Song.horizon, 1), (.start, 0)] {
            let original = try await ScoreLibrary.shared.importPDF(from: song.fixtureURL)
            addTeardownBlock { try await ScoreLibrary.shared.remove(original) }
            let copy = try await ScoreLibrary.shared.importPDF(from: original.url, copyOf: original)
            addTeardownBlock { try await ScoreLibrary.shared.remove(copy) }
            let draft = ArrangementDraft(copy)
            draft.suggestRows(using: try XCTUnwrap(copy.paper))
            let printed = draft.slices
            XCTAssertEqual(printed.count, Set(song.lines.map(\.bars)).count)
            draft.insertRepeat(from: 0, through: 0, after: 1)
            let edited = draft.slices
            let found = try await draft.readSigns { rows, score in
                try await ScoreLibrary.shared.signs(of: rows, in: score)
            }
            XCTAssertEqual(found, repeats, "\(song)")
            let resting = draft.slices.indices.filter { draft.slices[$0].rests == true }
            switch song {
            case .horizon:
                XCTAssertEqual(draft.slices.map(\.regions), (printed[...10] + printed[5...6] + printed[11...]).map(\.regions))
                XCTAssertEqual(resting, [2, 3, 15])
                XCTAssertEqual(Set(draft.slices.map(\.id)).count, draft.slices.count)
            case .start:
                XCTAssertEqual(draft.slices.map(\.id), edited.map(\.id), "a hand-made repeat stays when none is printed")
                XCTAssertEqual(resting, [16])
            }
            try await ScoreLibrary.shared.save(draft.edited)
        }
    }

    @MainActor func testCancelledLateScanPreservesManualRepeatsRestsAndSelection() async throws {
        // Exercise both mutation paths: rebuilding repeats and updating only rests.
        for signs in [[RowSigns(signs: [.start]), RowSigns(signs: [.end])],
                      [RowSigns(rests: true), RowSigns()]] {
            let draft = ArrangementDraft(SavedScore(title: "Manual", slices: [
                ScoreSlice(page: 1, top: 0, bottom: 0.5),
                ScoreSlice(page: 1, top: 0.5, bottom: 1)
            ]))
            let initial = draft.edited
            var finish: CheckedContinuation<[RowSigns], Never>?
            let started = expectation(description: "reader suspended")
            let scan = Task { @MainActor in
                try await draft.readSigns { _, _ in
                    await withCheckedContinuation { continuation in
                        finish = continuation
                        started.fulfill()
                    }
                }
            }
            await fulfillment(of: [started], timeout: 5)
            scan.cancel()
            // Edits made after dismissal must survive even a reader ignoring cancellation.
            draft.insertRepeat(from: 0, through: 0, after: 1)
            draft.toggleRest()
            draft.set(.cut, to: 0.1)
            let edited = draft.edited
            let selection = draft.selectedID
            let cut = draft.cut
            try XCTUnwrap(finish).resume(returning: signs)
            do {
                _ = try await scan.value
                XCTFail("Cancelled scan must throw CancellationError")
            } catch is CancellationError {
                // Cancellation is not a storage failure.
            }
            XCTAssertEqual(draft.edited, edited)
            XCTAssertEqual(draft.selectedID, selection)
            XCTAssertEqual(draft.cut, cut)
            draft.undo()
            XCTAssertNil(draft.selected?.rests)
            draft.undo()
            XCTAssertEqual(draft.edited, initial)
            XCTAssertFalse(draft.canUndo, "the cancelled scan must not create an item")
            draft.redo()
            draft.redo()
            XCTAssertEqual(draft.edited, edited)
        }
    }

    @MainActor func testReaderCancellationPropagatesWithoutChangingDraft() async throws {
        let draft = ArrangementDraft(SavedScore(title: "Manual", slices: [ScoreSlice(page: 1)]))
        draft.duplicate()
        draft.toggleRest()
        let edited = draft.edited
        let selection = draft.selectedID
        do {
            _ = try await draft.readSigns { _, _ in throw CancellationError() }
            XCTFail("Reader cancellation must propagate")
        } catch is CancellationError {}
        XCTAssertEqual(draft.edited, edited)
        XCTAssertEqual(draft.selectedID, selection)
    }

    @MainActor func testHistoryRestoresEveryEditWithVisitIDsRestsSelectionAndCut() {
        var first = ScoreSlice(page: 1, top: 0, bottom: 0.5)
        first.rests = true
        var score = SavedScore(title: "Manual", slices: [ScoreSlice(page: 1)])
        score.rowSlices = [first, ScoreSlice(page: 1, top: 0.5, bottom: 1),
                           ScoreSlice(page: 2), first.duplicate()]
        let operations: [(String, (ArrangementDraft) -> Void)] = [
            ("split", { $0.split() }),
            ("join", { $0.join(aspect: { _ in 1.5 }) }),
            ("duplicate", { $0.duplicate() }),
            ("move", { $0.move(by: -1) }),
            ("drop", { _ = $0.drop($0.slices[3].id, onto: $0.slices[0].id) }),
            ("delete", { $0.delete() }),
            ("rest", { $0.toggleRest() }),
            ("top seam", { $0.set(.top, to: 0.4) }),
            ("bottom", { $0.set(.bottom, to: 0.9) }),
            ("seam", { $0.moveSeam(after: 0, to: 0.6) }),
            ("repeat", { $0.insertRepeat(from: 0, through: 1, after: 3) }),
            ("page", { $0.insertPage(3) })
        ]
        for (name, operation) in operations {
            let draft = ArrangementDraft(score)
            draft.select(draft.slices[1].id)
            draft.set(.cut, to: 0.7)
            let before = draft.edited
            let selection = draft.selectedID
            let cut = draft.cut
            operation(draft)
            let after = draft.edited
            let afterSelection = draft.selectedID
            let afterCut = draft.cut
            XCTAssertNotEqual(after, before, name)
            XCTAssertTrue(draft.canUndo, name)
            draft.undo()
            XCTAssertEqual(draft.edited, before, name)
            XCTAssertEqual(draft.selectedID, selection, name)
            XCTAssertEqual(draft.cut, cut, name)
            XCTAssertTrue(draft.usesRows, name)
            XCTAssertFalse(draft.hasChanges, name)
            XCTAssertFalse(draft.canUndo, "one item per operation: \(name)")
            XCTAssertTrue(draft.canRedo, name)
            draft.redo()
            XCTAssertEqual(draft.edited, after, name)
            XCTAssertEqual(draft.selectedID, afterSelection, name)
            XCTAssertEqual(draft.cut, afterCut, name)
            XCTAssertFalse(draft.canRedo, name)
        }
    }

    @MainActor func testHistoryLeavesTitlesAndManualNavigationIndependentAndBranchesOnEdit() {
        let original = SavedScore(title: "Original", slices: [ScoreSlice(page: 1), ScoreSlice(page: 2)])
        let draft = ArrangementDraft(original)
        draft.title = "Before edit"
        draft.select(draft.slices[1].id)
        draft.set(.cut, to: 0.3)
        XCTAssertFalse(draft.canUndo)
        draft.duplicate()
        let duplicate = draft.selectedID
        draft.title = "Typed later"
        draft.select(draft.slices[0].id)
        draft.set(.cut, to: 0.8)
        draft.undo()
        XCTAssertEqual(draft.slices, original.slices)
        XCTAssertEqual(draft.selectedID, original.slices[1].id)
        XCTAssertEqual(draft.cut, 0.3)
        XCTAssertEqual(draft.title, "Typed later")
        draft.title = original.title
        XCTAssertFalse(draft.hasChanges)
        draft.redo()
        XCTAssertEqual(draft.slices.last?.id, duplicate)
        XCTAssertEqual(draft.title, original.title)
        XCTAssertTrue(draft.hasChanges)
        draft.undo()
        draft.select(draft.slices[0].id)
        draft.set(.cut, to: 0.2)
        draft.toggleRest()
        XCTAssertFalse(draft.canRedo)
        draft.undo()
        XCTAssertEqual(draft.slices, original.slices)
        XCTAssertEqual(draft.selectedID, original.slices[0].id)
        XCTAssertEqual(draft.cut, 0.2)
    }

    @MainActor func testNoOpsAndFailedScansKeepRedoAndDoNotCreateHistory() async throws {
        let draft = ArrangementDraft(SavedScore(title: "Manual", slices: [ScoreSlice(page: 1)]))
        draft.duplicate()
        draft.undo()
        draft.move(by: 0)
        draft.move(by: -1)
        draft.delete()
        draft.join(with: 4)
        draft.insertRepeat(from: 1, through: 0, after: 0)
        XCTAssertFalse(draft.drop(UUID(), onto: draft.slices[0].id))
        draft.set(.top, to: 0)
        draft.set(.bottom, to: 1)
        draft.set(.top, to: .nan)
        draft.set(.cut, to: 0.2)
        draft.moveSeam(after: 0, to: 0.4)
        let count = try await draft.readSigns { _, _ in [RowSigns()] }
        XCTAssertEqual(count, 0)
        for error in [CancellationError(), URLError(.badServerResponse)] as [Error] {
            do {
                _ = try await draft.readSigns { _, _ in throw error }
                XCTFail("Scan must propagate its error")
            } catch {}
            XCTAssertFalse(draft.canUndo)
            XCTAssertTrue(draft.canRedo)
        }
        draft.redo()
        XCTAssertEqual(draft.slices.count, 2)
        draft.undo()
        XCTAssertFalse(draft.canUndo)
    }

    @MainActor func testRepeatedVisitsKeepIndependentRestSelectionAndDraftTitles() {
        let first = ScoreSlice(page: 1)
        let visit = first.duplicate()
        let score = SavedScore(title: "Original", slices: [first, visit])
        let draft = ArrangementDraft(score)
        let other = ArrangementDraft(score)
        draft.select(visit.id)
        draft.set(.cut, to: 0.3)
        draft.toggleRest()
        draft.title = "Typing"
        XCTAssertNil(draft.slices[0].rests)
        XCTAssertEqual(draft.slices[1].rests, true)
        draft.undo()
        XCTAssertEqual(draft.slices, [first, visit])
        XCTAssertEqual(draft.selectedID, visit.id)
        XCTAssertEqual(draft.cut, 0.3)
        XCTAssertEqual(draft.title, "Typing")
        draft.redo()
        XCTAssertNil(draft.slices[0].rests)
        XCTAssertEqual(draft.slices[1].rests, true)
        XCTAssertEqual(other.slices, [first, visit])
        XCTAssertEqual(other.title, "Original")
        XCTAssertFalse(other.canUndo)
    }

    @MainActor func testAutomaticRecognitionIsOneUndoableEditIncludingRestsAndManualRepeats() async throws {
        for signs in [[RowSigns(signs: [.start]), RowSigns(signs: [.end])],
                      [RowSigns(rests: true), RowSigns()]] {
            let draft = ArrangementDraft(SavedScore(title: "Manual", slices: [
                ScoreSlice(page: 1, top: 0, bottom: 0.5),
                ScoreSlice(page: 1, top: 0.5, bottom: 1)
            ]))
            draft.insertRepeat(from: 0, through: 0, after: 1)
            draft.set(.cut, to: 0.1)
            let manual = draft.slices
            let selection = draft.selectedID
            _ = try await draft.readSigns { _, _ in signs }
            let recognized = draft.slices
            XCTAssertNotEqual(recognized, manual)
            draft.undo()
            XCTAssertEqual(draft.slices, manual)
            XCTAssertEqual(draft.selectedID, selection)
            XCTAssertEqual(draft.cut, 0.1)
            draft.redo()
            XCTAssertEqual(draft.slices, recognized)
            draft.undo()
            draft.undo()
            XCTAssertFalse(draft.canUndo)
            XCTAssertFalse(draft.hasChanges)
        }
    }

    @MainActor func testNestedGestureGroupingAndRowConversionRestoreFullState() throws {
        let paper = try JSONDecoder().decode(PageGeometry.self, from:
            Data(#"{"aspect":1.5,"rows":[0,0.4],"boundaries":[0.4]}"#.utf8))
        let original = SavedScore(title: "Manual", slices: [ScoreSlice(page: 1)])
        let draft = ArrangementDraft(original)
        draft.suggestRows(using: [paper])
        let rows = draft.slices
        XCTAssertEqual(rows.count, 2)
        draft.suggestRows(using: [paper])
        draft.undo()
        XCTAssertFalse(draft.usesRows)
        XCTAssertEqual(draft.edited, original)
        XCTAssertFalse(draft.canUndo)
        draft.redo()
        XCTAssertTrue(draft.usesRows)
        XCTAssertEqual(draft.slices, rows)
        draft.beginHistoryGroup()
        draft.set(.bottom, to: 0.45)
        draft.beginHistoryGroup()
        draft.set(.bottom, to: 0.5)
        draft.endHistoryGroup()
        draft.set(.bottom, to: 0.55)
        draft.endHistoryGroup()
        draft.undo()
        XCTAssertEqual(draft.slices, rows)
        draft.undo()
        XCTAssertEqual(draft.edited, original)
        draft.redo()
        draft.redo()
        XCTAssertEqual(draft.slices[0].bottom, 0.55)
        XCTAssertEqual(draft.slices[1].top, 0.55)
        draft.undo()
        draft.beginHistoryGroup()
        draft.set(.bottom, to: 0.45)
        draft.set(.bottom, to: 0.4)
        draft.endHistoryGroup()
        XCTAssertTrue(draft.canRedo, "a gesture with no net edit preserves the branch")
    }

    @MainActor func testHistoryBoundsCountAndSliceSlotsButKeepsOneHugeUndo() {
        for (size, edits, retained) in [(1, 35, 30), (1_000, 25, 20), (20_001, 2, 1)] {
            let original = SavedScore(title: "Manual", slices: (0..<size).map { ScoreSlice(page: $0 + 1) })
            let draft = ArrangementDraft(original)
            for _ in 0..<edits { draft.toggleRest() }
            var undone = 0
            while draft.canUndo { draft.undo(); undone += 1 }
            XCTAssertEqual(undone, retained, "\(size) slices")
            var redone = 0
            while draft.canRedo { draft.redo(); redone += 1 }
            XCTAssertEqual(redone, retained, "\(size) slices")
            XCTAssertEqual(draft.slices[0].rests == true, edits % 2 == 1)
        }
    }

    func testCancelledLibraryScanThrowsCancellationRatherThanStorageError() async {
        let scan = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await ScoreLibrary.shared.signs(of: [], in: SavedScore(title: "Missing", slices: []))
        }
        do {
            _ = try await scan.value
            XCTFail("Cancelled library scan must throw CancellationError")
        } catch is CancellationError {
        } catch {
            XCTFail("Expected CancellationError, got \(error)")
        }
    }

    func testRestingLinesThatStayOnScreenTurnAsSoonAsTheyBegin() {
        let map = BeatMap(song: .horizon)
        var options = TurnOptions(song: .horizon)
        options.earlyBars = 1
        func plan(overlap: Int) -> TurnPlan {
            let pages = ReadingLayout.responsive(song: .horizon, rows: [], size: CGSize(width: 976, height: 3000),
                                                 options: LayoutOptions(rowLimit: 3, overlap: overlap), position: 0).pages
            return TurnPlan(map: map, pages: pages, options: options)
        }
        // Lines 2 and 3 (bars 10-17) print only the melody. Line 4 is the bass again.
        let kept = plan(overlap: 1)
        XCTAssertEqual(kept.pages[1].visibleStart, 2)
        XCTAssertEqual(kept.pages[1].id, 3)
        XCTAssertEqual(kept.layout(at: map.starts[2] - 1).index, 0)
        XCTAssertEqual(kept.layout(at: map.starts[2]).index, 1, "bar 10 begins the retained line of rests")
        XCTAssertEqual(kept.pages[2].id, 5)
        let bar = map.downbeats.firstIndex(of: map.starts[5]) ?? 0
        XCTAssertEqual(kept.layout(at: map.downbeats[bar - 1] - 1).index, 1)
        XCTAssertEqual(kept.layout(at: map.downbeats[bar - 1]).index, 2, "a played line still turns one bar early")
        let plain = plan(overlap: 0)
        XCTAssertEqual(plain.pages[1].id, 3)
        XCTAssertEqual(plain.layout(at: map.starts[3] - 1).index, 0, "a line that leaves the screen is read to its end")
    }
}
