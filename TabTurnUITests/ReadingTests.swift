import UIKit
import XCTest

@MainActor
final class ReadingTests: XCTestCase {
    let app = XCUIApplication()

    override func setUp() async throws {
        try await super.setUp()
        app.launchEnvironment["TABTURN_TEST_LIBRARY"] = UUID().uuidString
    }

    func testFirstImportShowsReaderWithDismissibleTipAfterEditorTutorial() throws {
        try checkFirstImport(editorGuideSeen: true)
    }

    func testFirstImportOpensReaderAndEditsOnlyOnRequest() throws {
        try checkFirstImport(editorGuideSeen: false)
    }

    private func checkFirstImport(editorGuideSeen: Bool) throws {
        continueAfterFailure = false
        let url = FileManager.default.temporaryDirectory.appending(path: "review-\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let labels = editorGuideSeen ? [""] : ["", "Fine.", "", "D.C. al Fine"]
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 210)).writePDF(to: url) { context in
            for label in labels {
                context.beginPage()
                for line in 0..<5 {
                    context.cgContext.fill(CGRect(x: 22, y: 80 + line * 6, width: 356, height: 1))
                }
                context.cgContext.fill(CGRect(x: 375, y: 80, width: 1, height: 25))
                (label as NSString).draw(at: CGPoint(x: 291, y: 105),
                                         withAttributes: [.font: UIFont.systemFont(ofSize: 10)])
            }
        }
        app.launchEnvironment["TABTURN_TEST_OPEN_PDF"] = url.path
        app.launchArguments = ["-editorGuideSeen", editorGuideSeen ? "YES" : "NO", "-scanNoticeSeen", "NO"]
        app.launch()
        let songs = app.buttons["songs"]
        let edit = app.buttons["reviewImport"]
        let close = app.buttons["dismissImportTip"]
        let guide = app.buttons["guideDone"]
        let cancel = app.buttons["editorCancel"]
        XCTAssertTrue(songs.waitForExistence(timeout: 14))
        XCTAssertFalse(cancel.exists)
        XCTAssertFalse(guide.exists)
        XCTAssertTrue(app.buttons["layout"].isHittable)
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        XCTAssertTrue(close.isHittable)
        XCTAssertFalse(app.webViews.firstMatch.exists)
        capture("import-reader")
        if editorGuideSeen {
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 4))
            XCTAssertTrue(songs.isHittable)
            XCTAssertFalse(cancel.exists)
        } else {
            edit.tap()
            XCTAssertTrue(guide.waitForExistence(timeout: 6))
            let rights = app.descendants(matching: .any)["scoreRightsNotice"].firstMatch
            XCTAssertTrue(rights.waitForExistence(timeout: 3))
            XCTAssertTrue(rights.label.contains("개발자에게 보내거나 모델 학습에 쓰지 않습니다"))
            XCTAssertTrue(app.descendants(matching: .any)["scanReviewNotice"].exists)
            guide.tap()
            XCTAssertTrue(app.buttons["editorHelp"].waitForExistence(timeout: 5))
            XCTAssertEqual(app.staticTexts["readingSummary"].label, "다시 연주하는 줄 2개")
            app.buttons["editorPlayback"].tap()
            XCTAssertTrue(app.buttons["closePlayback"].waitForExistence(timeout: 5))
            app.buttons["closePlayback"].tap()
            XCTAssertTrue(cancel.waitForExistence(timeout: 5))
            XCTAssertFalse(guide.exists)
            cancel.tap()
            XCTAssertTrue(songs.waitForExistence(timeout: 5))
            XCTAssertFalse(close.exists)
        }
        deleteCurrentTestImport()
        app.terminate()
        app.launchArguments = ["-editorGuideSeen", "YES"]
        app.launch()
        XCTAssertTrue(songs.waitForExistence(timeout: 12))
        XCTAssertFalse(close.exists)
        XCTAssertFalse(cancel.exists)
        capture("next-import-reader")
        songs.tap()
        let editor = app.buttons["editScore"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["rescanCopy"].exists)
        editor.tap()
        let help = app.buttons["editorHelp"]
        XCTAssertTrue(help.waitForExistence(timeout: 5))
        XCTAssertFalse(guide.exists)
        help.tap()
        XCTAssertTrue(app.descendants(matching: .any)["scanReviewNotice"].waitForExistence(timeout: 5))
        guide.tap()
        deleteCurrentTestImport()
    }

    private func deleteCurrentTestImport() {
        if app.buttons["editorCancel"].exists { app.buttons["editorCancel"].tap() }
        XCTAssertTrue(app.buttons["songs"].waitForExistence(timeout: 4))
        app.buttons["songs"].tap()
        app.buttons["deleteScore"].tap()
        app.buttons.matching(identifier: "confirmDelete").firstMatch.tap()
        XCTAssertTrue(app.buttons["importPDF"].waitForExistence(timeout: 5))
    }

    func testBackingDismissDoesNotStartPlaybackAndBackRestoresReadingPosition() {
        openReader()
        app.buttons["next"].tap()
        XCTAssertFalse(app.buttons["autoTurn"].exists)
        app.buttons["backing"].tap()
        XCTAssertTrue(app.buttons["importAudio"].waitForExistence(timeout: 5))
        capture("segno-track-chooser")
        app.buttons["닫기"].tap()
        XCTAssertFalse(app.buttons["playBacking"].exists)
        capture("segno-reader")
        app.buttons["libraryBack"].tap()
        let title = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "수평선 · back number,")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        XCTAssertTrue(app.staticTexts["22–37마디"].waitForExistence(timeout: 5))
    }

    func testReaderControlsStayAvailableAndSettingsLeadToChosenAction() {
        openReader()
        let paper = app.images["paper"]
        let back = app.buttons["libraryBack"]
        XCTAssertTrue(back.isHittable)
        capture("segno-controls")
        for button in ["songs", "backing", "layout", "fullScreen", "settings"] {
            let tool = app.buttons[button]
            XCTAssertTrue(tool.isHittable, button)
            XCTAssertFalse(tool.frame.intersects(paper.frame), button)
        }
        app.buttons["settings"].tap()
        XCTAssertTrue(app.buttons["settingsLayout"].waitForExistence(timeout: 4))
        capture("segno-settings")
        app.buttons["settingsLayout"].tap()
        XCTAssertTrue(app.buttons["cancelLayout"].waitForExistence(timeout: 5))
        app.buttons["cancelLayout"].tap()
        app.buttons["settings"].tap()
        app.buttons["settingsBacking"].tap()
        XCTAssertTrue(app.buttons["importAudio"].waitForExistence(timeout: 5))
        app.buttons["닫기"].tap()
        app.buttons["next"].tap()
        app.buttons["songs"].tap()
        app.buttons["시작 · 가호"].tap()
        chooseFixedLayout()
        XCTAssertTrue(app.staticTexts["1–20마디"].waitForExistence(timeout: 4))
        app.buttons["songs"].tap()
        app.buttons["수평선 · back number"].tap()
        XCTAssertTrue(app.staticTexts["22–37마디"].waitForExistence(timeout: 4))
        back.tap()
        app.buttons["recentScores"].tap()
        let recent = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'open.'"))
        XCTAssertTrue(recent.firstMatch.label.hasPrefix("수평선"))
        capture("segno-recent")
    }

    func testSplashCoversTheLibraryUntilATapSkipsIt() {
        continueAfterFailure = false
        app.launchEnvironment["TABTURN_TEST_HOLD_SPLASH"] = "1"
        // On a populated shelf the import button lives in the native navigation bar.
        app.launchEnvironment["TABTURN_TEST_IMPORT"] = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().path
        app.launch()
        let splash = app.buttons["splash"]
        XCTAssertTrue(splash.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["importPDF"].exists)
        XCTAssertFalse(app.buttons["settings"].exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'open.'")).firstMatch.exists)
        capture("segno-splash")
        splash.tap()
        XCTAssertTrue(app.buttons["importPDF"].waitForExistence(timeout: 4))
        XCTAssertTrue(splash.waitForNonExistence(timeout: 4))
        XCTAssertTrue(app.buttons["importPDF"].isHittable)
        XCTAssertTrue(app.buttons["settings"].isHittable)
    }

    func testDarkPaperDimsTheSheetAndLightPaperRestoresIt() {
        openReader()
        XCTAssertGreaterThan(paperBrightness(), 0.8)
        choosePaper("어둡게")
        XCTAssertLessThan(paperBrightness(), 0.25)
        capture("segno-night")
        choosePaper("밝게")
        XCTAssertGreaterThan(paperBrightness(), 0.8)
    }

    private func choosePaper(_ tone: String) {
        app.buttons["settings"].tap()
        let picker = app.buttons["paperTone"]
        XCTAssertTrue(picker.waitForExistence(timeout: 4))
        picker.tap()
        app.buttons[tone].tap()
        app.buttons["done"].tap()
        XCTAssertTrue(app.images["paper"].waitForExistence(timeout: 4))
    }

    /// Mean brightness of the sheet on screen, 0 for black and 1 for white.
    private func paperBrightness() -> Double {
        guard let image = app.images["paper"].screenshot().image.cgImage else { return .nan }
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                    bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.interpolationQuality = .high
            context?.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        let sum = stride(from: 0, to: pixels.count, by: 4).reduce(0) { $0 + Int(pixels[$1]) + Int(pixels[$1 + 1]) + Int(pixels[$1 + 2]) }
        return Double(sum) / Double(side * side * 3 * 255)
    }

    func testCancelImportStaysInLibrary() {
        continueAfterFailure = false
        app.launch()
        let add = app.buttons["importPDF"]
        XCTAssertTrue(add.waitForExistence(timeout: 6))
        XCTAssertTrue(add.wait(for: \.isHittable, toEqual: true, timeout: 5))
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'open.'"))
        let count = rows.count
        capture(count == 0 ? "segno-empty" : "segno-existing")
        add.tap()
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["취소", "Cancel", "닫기", "Close"])).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 15))
        cancel.tap()
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, count)
        XCTAssertFalse(app.images["paper"].exists)
    }

    func testManageCopiesFromLibraryWithoutOpeningAScore() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["TABTURN_TEST_IMPORT"] = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().path
        app.launch()
        let original = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "수평선 · back number,")).firstMatch
        XCTAssertTrue(original.waitForExistence(timeout: 10))
        capture("segno-library")
        let more = app.buttons["more." + original.identifier.dropFirst(5)]
        XCTAssertTrue(more.exists)
        var created = [String]()
        for _ in 0..<2 {
            let ids = Set(app.buttons.allElementsBoundByIndex.map(\.identifier))
            more.tap()
            app.buttons["duplicateScore"].tap()
            let added = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'open.' AND NOT (identifier IN %@)", Array(ids))).firstMatch
            XCTAssertTrue(added.waitForExistence(timeout: 8))
            created.append(added.identifier)
        }
        let first = app.buttons[created[0]]
        let second = app.buttons[created[1]]
        let firstMenu = app.buttons["more." + created[0].dropFirst(5)]
        firstMenu.tap()
        app.buttons["toggleFavorite"].tap()
        firstMenu.tap()
        app.buttons["renameScore"].tap()
        let name = app.alerts.textFields.firstMatch
        name.tap()
        name.typeText("Encore")
        app.buttons["저장"].firstMatch.tap()
        let search = app.textFields["scoreSearch"]
        search.tap()
        search.typeText("encore")
        XCTAssertEqual(search.value as? String, "encore")
        XCTAssertTrue(first.exists)
        XCTAssertFalse(second.exists)
        capture("segno-filter")
        app.buttons["clearSearch"].tap()
        app.buttons["favoritesOnly"].tap()
        XCTAssertTrue(first.exists)
        XCTAssertFalse(second.exists)
        app.buttons["allScores"].tap()
        // Covers have no swipe; the list keeps it. The choice is stored, so put it back for the next launch.
        let layout = app.buttons["libraryLayout"]
        XCTAssertEqual(layout.label, "목록으로 보기")
        layout.tap()
        XCTAssertEqual(layout.label, "표지로 보기")
        capture("segno-list")
        first.swipeLeft()
        app.buttons["removeRow"].firstMatch.tap()
        capture("segno-confirm")
        app.buttons["취소"].firstMatch.tap()
        XCTAssertTrue(first.exists)
        layout.tap()
        XCTAssertEqual(layout.label, "목록으로 보기")
        app.buttons["selectScores"].tap()
        first.tap()
        second.tap()
        capture("segno-batch")
        app.buttons["deleteSelected"].tap()
        app.buttons.matching(identifier: "confirmDelete").firstMatch.tap()
        XCTAssertTrue(first.waitForNonExistence(timeout: 5))
        XCTAssertFalse(second.exists)
        XCTAssertTrue(original.exists)
        XCTAssertFalse(app.images["paper"].exists)
    }

    /// On Duo the reader keeps its tools beside the paper. The library and the
    /// editor's preview must use the same strip, and stay on top elsewhere.
    func testLibraryAndPreviewKeepToolsWhereTheReaderDoes() {
        continueAfterFailure = false
        app.launchArguments = ["-editorGuideSeen", "YES", "-libraryCovers", "YES"]
        app.launchEnvironment["TABTURN_TEST_IMPORT"] = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().path
        app.launch()
        let start = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "시작 · 가호,")).firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 14))
        let search = app.textFields["scoreSearch"].frame
        let shelf = ["importPDF", "libraryLayout", "selectScores", "settings"].map { app.buttons[$0].frame }
        capture("library-tools")
        app.buttons["selectScores"].tap()
        XCTAssertEqual(app.buttons["selectScores"].label, "취소")
        XCTAssertFalse(app.buttons["importPDF"].exists)
        let cancel = app.buttons["selectScores"].frame
        app.buttons["selectScores"].tap()
        XCTAssertEqual(app.buttons["selectScores"].label, "선택")
        start.tap()

        let layout = app.buttons["layout"]
        let full = app.buttons["fullScreen"]
        XCTAssertTrue(layout.waitForExistence(timeout: 6))
        let beside = abs(full.frame.midX - layout.frame.midX) < 3 && full.frame.minY >= layout.frame.maxY
        let readerSettings = app.buttons["settings"].frame
        if beside {
            for frame in shelf + [cancel] {
                XCTAssertGreaterThan(frame.minX, search.maxX, "\(frame)")
                XCTAssertEqual(frame.midX, readerSettings.midX, accuracy: 3)
            }
            for (upper, lower) in zip(shelf, shelf.dropFirst()) { XCTAssertLessThanOrEqual(upper.maxY, lower.minY) }
        } else {
            XCTAssertEqual(shelf[0].midY, shelf[3].midY, accuracy: 3)
            XCTAssertLessThan(shelf[3].maxX, shelf[0].minX)
            XCTAssertLessThanOrEqual(shelf[0].maxY, search.minY)
        }

        app.buttons["songs"].tap()
        app.buttons["editCopy"].tap()
        XCTAssertTrue(app.buttons["editorPlayback"].waitForExistence(timeout: 12))
        app.buttons["editorPlayback"].tap()
        let back = app.buttons["closePlayback"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        capture("preview-tools")
        XCTAssertFalse(app.buttons["libraryBack"].exists)
        XCTAssertEqual(abs(full.frame.midX - layout.frame.midX) < 3 && full.frame.minY >= layout.frame.maxY, beside)
        XCTAssertTrue(app.buttons["rewind"].exists)
        back.tap()
        XCTAssertTrue(app.buttons["editorCancel"].waitForExistence(timeout: 5))
    }

    func testLibraryWhitespaceAndEditorHistory() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launchEnvironment["TABTURN_TEST_IMPORT"] = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().path
        app.launch()
        let original = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "수평선 · back number,")).firstMatch
        XCTAssertTrue(original.waitForExistence(timeout: 15), app.debugDescription)
        let previous = Set(app.buttons.allElementsBoundByIndex.map(\.identifier))
        capture("history-library")
        // Tap the empty part of the label, not the text or chevron.
        original.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["songs"].waitForExistence(timeout: 5))
        app.buttons["songs"].tap()
        app.buttons["editCopy"].tap()
        if app.buttons["guideDone"].waitForExistence(timeout: 3) { app.buttons["guideDone"].tap() }
        let split = app.buttons["splitSlice"]
        let undo = app.buttons["undoEdit"]
        let redo = app.buttons["redoEdit"]
        XCTAssertTrue(split.waitForExistence(timeout: 10))
        XCTAssertTrue(undo.exists && redo.exists)
        XCTAssertFalse(undo.isEnabled)
        XCTAssertFalse(redo.isEnabled)
        capture("history-before")
        // One continuous drag may emit many changes but is a single edit.
        if !app.buttons["위 끝"].exists { app.buttons["조정할 경계"].tap() }
        app.buttons["위 끝"].tap()
        let preview = app.descendants(matching: .any)["editorPreview"].firstMatch
        let start = preview.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12))
        let end = preview.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        start.press(forDuration: 0.15, thenDragTo: end)
        XCTAssertTrue(undo.isEnabled)
        undo.tap()
        XCTAssertFalse(undo.isEnabled)
        XCTAssertFalse(app.buttons["editorSave"].isEnabled)
        XCTAssertTrue(redo.isEnabled)
        split.tap()
        XCTAssertFalse(redo.isEnabled)
        XCTAssertTrue(app.staticTexts["구간 5개"].waitForExistence(timeout: 3))
        XCTAssertTrue(undo.isEnabled)
        undo.tap()
        XCTAssertTrue(app.staticTexts["구간 4개"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["order.0"].isSelected)
        XCTAssertFalse(app.buttons["editorSave"].isEnabled)
        XCTAssertTrue(redo.isEnabled)
        XCUIDevice.shared.orientation = .landscapeLeft
        capture("history-landscape")
        redo.tap()
        XCTAssertTrue(app.staticTexts["구간 5개"].waitForExistence(timeout: 3))
        XCTAssertFalse(redo.isEnabled)
        XCUIDevice.shared.orientation = .portrait
        capture("history-redone")
        app.buttons["editorSave"].tap()
        XCTAssertTrue(app.staticTexts["1 / 5쪽"].waitForExistence(timeout: 6))
        app.buttons["songs"].tap()
        app.buttons["library"].tap()
        XCTAssertTrue(original.waitForExistence(timeout: 5))
        let created = app.buttons.allElementsBoundByIndex.filter {
            $0.identifier.hasPrefix("open.") && !previous.contains($0.identifier)
        }
        XCTAssertEqual(created.count, 1)
        let copy = created[0]
        XCTAssertTrue(copy.label.contains("사본"))
        let id = copy.identifier
        capture("history-saved")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons[id].waitForExistence(timeout: 10))
        app.buttons[id].tap()
        XCTAssertTrue(app.staticTexts["1 / 5쪽"].waitForExistence(timeout: 5))
        app.buttons["songs"].tap()
        app.buttons["deleteScore"].tap()
        app.buttons.matching(identifier: "confirmDelete").firstMatch.tap()
        XCTAssertTrue(original.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons[id].exists)
    }

    func testReadingScannedOpeningWithCenteredTempoAndChord() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let url = FileManager.default.temporaryDirectory.appending(path: "scan-\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let bounds = CGRect(x: 0, y: 0, width: 500, height: 704)
        let scan = UIGraphicsImageRenderer(bounds: bounds).image { context in
            UIColor.white.setFill()
            context.fill(bounds)
            UIColor.black.setFill()
            for (label, y, size) in [("Evening Song", 18, 28), ("Kim Su", 61, 13), ("BPM 120    Am7", 85, 14)] {
                let font = [NSAttributedString.Key.font: UIFont.boldSystemFont(ofSize: CGFloat(size))]
                let width = (label as NSString).size(withAttributes: font).width
                (label as NSString).draw(at: CGPoint(x: 250 - width / 2, y: CGFloat(y)), withAttributes: font)
            }
            for y in [166, 306, 446, 586] {
                for line in 0..<5 { context.fill(CGRect(x: 25, y: y + line * 6, width: 450, height: 1)) }
                context.fill(CGRect(x: 474, y: y, width: 1, height: 25))
            }
        }
        try UIGraphicsPDFRenderer(bounds: bounds).writePDF(to: url) { context in
            context.beginPage()
            scan.draw(in: bounds)
        }
        app.launchEnvironment["TABTURN_TEST_OPEN_PDF"] = url.path
        app.launchArguments = ["-scanNoticeSeen", "YES", "-importRowLimit", "1"]
        app.launch()
        XCTAssertTrue(app.staticTexts["1 / 4쪽"].waitForExistence(timeout: 14))
        XCTAssertTrue(app.images["paper"].waitForExistence(timeout: 5))
        capture("scan-opening")
        app.buttons["next"].tap()
        XCTAssertTrue(app.staticTexts["2 / 4쪽"].waitForExistence(timeout: 5))
        deleteCurrentTestImport()
    }

    func testOpeningMusicAndOriginalPageRemainAvailableWhenChangingLayout() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        app.launchEnvironment["TABTURN_TEST_OPEN_PDF"] = root.appending(path: "output/demo/Five Lines.pdf").path
        app.launchArguments = ["-scanNoticeSeen", "YES", "-importRowLimit", "1"]
        app.launch()
        XCTAssertTrue(app.staticTexts["1 / 5쪽"].waitForExistence(timeout: 14))
        XCTAssertTrue(app.images["paper"].waitForExistence(timeout: 5))
        capture("title-first-line")
        app.buttons["layout"].tap()
        app.buttons["fixedLayout"].tap()
        app.buttons["applyLayout"].tap()
        XCTAssertTrue(app.staticTexts["1 / 1쪽"].waitForExistence(timeout: 5))
        capture("title-original")
        app.buttons["layout"].tap()
        app.buttons["autoLayout"].tap()
        app.buttons["applyLayout"].tap()
        XCTAssertTrue(app.buttons["applyLayout"].waitForNonExistence(timeout: 5))
        capture("title-auto")
        deleteCurrentTestImport()
    }

    func testAutoLayoutKeepsTheTallPreviousLineOnlyWhenEnabled() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let url = FileManager.default.temporaryDirectory.appending(path: "lines-\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 120))
        try renderer.writePDF(to: url) { context in
            for (index, height) in [660, 120, 120].enumerated() {
                context.beginPage(withBounds: CGRect(x: 0, y: 0, width: 400, height: height), pageInfo: [:])
                let y = height - 78
                ("\(index + 1)" as NSString).draw(at: CGPoint(x: 12, y: y + 2),
                                                withAttributes: [.font: UIFont.boldSystemFont(ofSize: 18)])
                for line in 0..<5 {
                    context.cgContext.fill(CGRect(x: 40, y: y + line * 7, width: 340, height: 1))
                }
                context.cgContext.fill(CGRect(x: 379, y: y, width: 1, height: 29))
            }
        }
        app.launchEnvironment["TABTURN_TEST_OPEN_PDF"] = url.path
        app.launchArguments = ["-scanNoticeSeen", "YES", "-importRowLimit", "0"]
        app.launch()
        let layout = app.buttons["layout"]
        XCTAssertTrue(layout.waitForExistence(timeout: 10))
        layout.tap()
        app.buttons["overlap.0"].tap()
        app.buttons["applyLayout"].tap()
        XCTAssertTrue(app.staticTexts["1 / 2쪽"].waitForExistence(timeout: 4))
        layout.tap()
        app.buttons["overlap.1"].tap()
        app.buttons["applyLayout"].tap()
        XCTAssertTrue(app.staticTexts["1 / 3쪽"].waitForExistence(timeout: 4))
        app.buttons["next"].tap()
        XCTAssertTrue(app.staticTexts["원본 2쪽"].waitForExistence(timeout: 4))
        capture("autoPreviousLine")
        app.buttons["next"].tap()
        XCTAssertTrue(app.staticTexts["원본 3쪽"].waitForExistence(timeout: 4))
        capture("autoRestoredWidth")
        deleteCurrentTestImport()
    }

    func testChangingLinesAppliesWithoutActivatingThePageTurnUnderneath() {
        openReader()
        let apply = app.buttons["applyLayout"]
        let next = app.buttons["next"]
        XCTAssertTrue(apply.waitForNonExistence(timeout: 3))
        XCTAssertTrue(next.isHittable)
        app.buttons["layout"].tap()
        app.buttons["autoLayout"].tap()
        app.buttons["rowLimit.1"].tap()
        XCTAssertTrue(apply.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertFalse(next.exists && next.isHittable)
        apply.tap()
        XCTAssertTrue(apply.waitForNonExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["1–4마디"].waitForExistence(timeout: 3))
        XCTAssertTrue(next.isHittable)
        next.tap()
        XCTAssertTrue(app.staticTexts["5–9마디"].waitForExistence(timeout: 3))
    }

    func testFullScreenFitsAndCanChangeRowsWithoutTurningOnDismiss() {
        verifyFullScreen(rotating: true)
    }

    func testFullScreenInCurrentWindow() {
        verifyFullScreen(rotating: false)
    }

    private func verifyFullScreen(rotating: Bool) {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launchEnvironment["TABTURN_TEST_IMPORT"] = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().path
        app.launch()
        let start = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "시작 · 가호,")).firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        start.tap()
        let full = app.buttons["fullScreen"]
        XCTAssertTrue(full.waitForExistence(timeout: 3))
        let paper = app.images["paper"]
        func enterFullScreen(captureBefore: Bool) {
            if rotating {
                // The closed Duo can keep a fixed, portrait-shaped app window when
                // the device rotates. On regular phones still require actual reflow.
                let portrait = paper.frame
                let window = app.frame
                let layout = app.buttons["layout"]
                let verticalTools = abs(full.frame.midX - layout.frame.midX) < 3 &&
                                    abs(full.frame.midY - layout.frame.midY) > 32
                let rotated = expectation(for: NSPredicate { _, _ in
                    MainActor.assumeIsolated {
                        let current = paper.frame
                        guard current.width > 0, current.height > 0, full.isHittable else { return false }
                        if current != portrait { return true }
                        return verticalTools && XCUIDevice.shared.orientation.isLandscape &&
                            self.app.frame == window && layout.isHittable &&
                            abs(full.frame.midX - layout.frame.midX) < 3
                    }
                }, evaluatedWith: paper)
                XCUIDevice.shared.orientation = .landscapeLeft
                wait(for: [rotated], timeout: 8)
                print("Reflow: side=\(verticalTools), window=\(window.size) -> \(app.frame.size), sheet=\(portrait.size) -> \(paper.frame.size)")
            }
            let previousHeight = paper.frame.height
            if captureBefore { capture("beforeFull") }
            full.tap()
            XCTAssertTrue(app.buttons["songs"].waitForNonExistence(timeout: 4))
            XCTAssertFalse(app.buttons["next"].exists)
            XCTAssertGreaterThan(paper.frame.height, previousHeight)
        }
        enterFullScreen(captureBefore: true)
        capture("fullStart")
        let middle = paper.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.tap()
        let reset = app.buttons["resetLayout"]
        XCTAssertTrue(reset.waitForExistence(timeout: 3))
        reset.tap()
        app.buttons["rowLimit.2"].tap()
        capture("quickLayout")
        app.buttons["applyLayout"].tap()
        XCTAssertTrue(reset.waitForNonExistence(timeout: 3))
        let first = paper.label
        XCTAssertTrue(first.contains("1–8마디"), first)
        middle.tap()
        app.buttons["rowLimit.1"].tap()
        app.buttons["cancelLayout"].tap()
        XCTAssertEqual(first, paper.label)
        middle.tap()
        let outside = paper.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.08))
        outside.tap()
        XCTAssertTrue(reset.waitForNonExistence(timeout: 3))
        XCTAssertEqual(first, paper.label)
        paper.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(paper.label.contains("9–12마디"), paper.label)
        capture("fullNext")
        middle.tap()
        app.buttons["exitFull"].tap()
        XCTAssertTrue(full.waitForExistence(timeout: 3))
        XCUIDevice.shared.orientation = .portrait
        app.terminate()
        app.launch()
        XCTAssertTrue(start.waitForExistence(timeout: 6))
        start.tap()
        XCTAssertTrue(full.waitForExistence(timeout: 3))
        enterFullScreen(captureBefore: false)
        XCTAssertEqual(first, paper.label)
        paper.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(reset.waitForExistence(timeout: 3))
        reset.tap()
        app.buttons["applyLayout"].tap()
    }

    private func openReader() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["TABTURN_TEST_IMPORT"] = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().path
        app.launch()
        openHorizon()
    }

    private func openHorizon() {
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "수평선 · back number,")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 6), app.debugDescription)
        row.tap()
        chooseFixedLayout()
        XCTAssertTrue(app.staticTexts["1–21마디"].waitForExistence(timeout: 4))
    }

    // The original page numbers are a compatibility contract for fixed arrangements.
    private func chooseFixedLayout() {
        let button = app.buttons["layout"]
        XCTAssertTrue(button.waitForExistence(timeout: 4))
        button.tap()
        app.buttons["fixedLayout"].tap()
        app.buttons["applyLayout"].tap()
    }

    private func useTwoRows() {
        app.buttons["layout"].tap()
        app.buttons["resetLayout"].tap()
        app.buttons["rowLimit.2"].tap()
        app.buttons["applyLayout"].tap()
        XCTAssertTrue(app.staticTexts["1–9마디"].waitForExistence(timeout: 3))
    }

    func testRightsAndDecliningVideoLeaveLocalMusicAvailable() {
        app.launchArguments += ["-youTubePrivacyV1", "NO"]
        openReader()
        app.buttons["settings"].tap()
        let notice = app.buttons["rightsNotice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        if !notice.isHittable { app.swipeUp() }
        notice.tap()
        XCTAssertTrue(app.navigationBars["저작권 및 개인정보"].waitForExistence(timeout: 4))
        capture("rights")
        // A folded window may end between the adjacent policy links.
        for name in ["youtubeTerms", "googlePrivacy"] {
            let link = app.descendants(matching: .any)[name].firstMatch
            for _ in 0..<3 {
                if link.exists && link.isHittable { break }
                app.swipeUp()
            }
            XCTAssertTrue(link.waitForExistence(timeout: 4))
            XCTAssertTrue(link.isHittable)
        }
        capture("privacy")
        goBackInSettings()
        app.buttons["done"].tap()
        app.buttons["backing"].tap()
        app.buttons["videoSearch"].tap()
        XCTAssertTrue(app.buttons["allowYouTube"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.webViews.firstMatch.exists)
        XCTAssertEqual(app.sheets.count, 0)
        capture("videoNotice")
        app.buttons["denyYouTube"].tap()
        XCTAssertTrue(app.buttons["importAudio"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.textFields["videoQuery"].exists)
        XCTAssertFalse(app.webViews.firstMatch.exists)
        app.buttons["닫기"].tap()
        XCTAssertTrue(app.buttons["backing"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["playBacking"].exists)
    }

    private func goBackInSettings() {
        let sideBack = app.buttons["BackButton"]
        (sideBack.exists ? sideBack : app.navigationBars.buttons.element(boundBy: 0)).tap()
    }

    private func continueVideoIfNeeded() {
        let allow = app.buttons["allowYouTube"]
        if allow.waitForExistence(timeout: 1.5) { allow.tap() }
    }

    func testSearchYouTubeInReaderWithoutPastingALink() {
        openReader()
        app.buttons["backing"].tap()
        let search = app.buttons["videoSearch"]
        XCTAssertTrue(search.waitForExistence(timeout: 4))
        search.tap()
        continueVideoIfNeeded()
        let field = app.textFields["videoQuery"]
        XCTAssertTrue(field.waitForExistence(timeout: 4))
        XCTAssertFalse(app.webViews.firstMatch.exists)
        let submit = app.buttons["submitVideoSearch"]
        XCTAssertTrue(submit.isEnabled)
        XCTAssertEqual(app.sheets.count, 0)
        capture("beforeSearch")
        submit.tap()
        let web = app.webViews.firstMatch
        let problem = app.buttons["retryVideoSearch"]
        let result = expectation(for: NSPredicate { _, _ in
            MainActor.assumeIsolated {
                problem.exists || (web.exists && (web.links.firstMatch.exists || web.staticTexts.firstMatch.exists))
            }
        }, evaluatedWith: app)
        wait(for: [result], timeout: 30)
        capture(problem.exists ? "youtubeUnavailable" : "youtubeSearch")
        app.buttons["closeVideoSearch"].tap()
        XCTAssertTrue(search.waitForExistence(timeout: 4))
        app.buttons["닫기"].tap()
        XCTAssertTrue(app.buttons["backing"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["playBacking"].exists)
    }

    func testOpenVideoFromLiveSearchAndKeepPlayerOnRotation() throws {
        openReader()
        app.buttons["layout"].tap()
        app.buttons["resetLayout"].tap()
        app.buttons["applyLayout"].tap()
        app.buttons["backing"].tap()
        app.buttons["videoSearch"].tap()
        continueVideoIfNeeded()
        let search = app.buttons["submitVideoSearch"]
        XCTAssertTrue(search.waitForExistence(timeout: 4))
        search.tap()
        let web = app.webViews.firstMatch
        let song = web.links.matching(NSPredicate(format: "label CONTAINS[c] 'back number' AND label CONTAINS '수평선'")).firstMatch
        guard song.waitForExistence(timeout: 18) else {
            capture("noMatchingResult")
            throw XCTSkip("현재 YouTube 검색 결과에 테스트 곡의 영상 링크가 없습니다.")
        }
        capture("searchResults")
        let selectedTitle = song.label
        song.tap()
        let connect = app.buttons["connectSearchVideo"]
        // A live result can shift as thumbnails finish loading. If the first
        // tap left the exact result in place, select it once more.
        if !connect.waitForExistence(timeout: 4), song.exists, song.isHittable, song.label == selectedTitle {
            song.tap()
        }
        XCTAssertTrue(connect.waitForExistence(timeout: 10))
        capture("chooseVideo")
        connect.tap()
        let play = app.buttons["playBacking"]
        XCTAssertTrue(play.waitForExistence(timeout: 6))
        XCTAssertFalse(search.exists)
        let alert = app.alerts["넘김과 연습 안내"]
        let ready = expectation(for: NSPredicate { _, _ in
            MainActor.assumeIsolated { alert.exists || play.isEnabled }
        }, evaluatedWith: app)
        wait(for: [ready], timeout: 22)
        if !alert.exists {
            let time = app.staticTexts["mediaTime"]
            let started = expectation(for: NSPredicate { _, _ in
                MainActor.assumeIsolated { alert.exists || (time.exists && !time.label.hasPrefix("0:00")) }
            }, evaluatedWith: app)
            play.tap()
            wait(for: [started], timeout: 22)
        }
        if alert.exists {
            capture("searchPlaybackDenied")
            alert.buttons["확인"].tap()
            XCTAssertTrue(app.buttons["finishVideo"].exists)
            throw XCTSkip("선택한 영상이 외부 재생을 허용하지 않거나 연결할 수 없습니다.")
        }
        let record = app.buttons["recordTurns"]
        XCTAssertTrue(record.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["quickStart"].exists)
        XCTAssertFalse(app.buttons["finishRecording"].exists)
        capture("playingSearchResult")
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        let paper = app.images["paper"]
        XCTAssertTrue(paper.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(app.webViews.firstMatch.frame.height, 200)
        XCTAssertGreaterThanOrEqual(app.webViews.firstMatch.frame.width, 200)
        XCTAssertGreaterThan(paper.frame.width, 200)
        XCTAssertTrue(play.label.contains("일시정지"))
        XCTAssertTrue(record.isHittable)
        XCTAssertFalse(app.buttons["finishRecording"].exists)
        record.tap()
        XCTAssertTrue(app.buttons["finishRecording"].waitForExistence(timeout: 4))
        capture("playingSearchLandscape")
        play.tap()
        app.buttons["rewind"].tap()
        XCTAssertFalse(app.buttons["finishRecording"].exists)
    }

    func testAttachYouTubeAndReturnToScore() {
        openReader()
        useTwoRows()
        let button = app.buttons["backing"]
        XCTAssertTrue(button.waitForExistence(timeout: 3))
        button.tap()
        app.buttons["videoLinkOptions"].firstMatch.tap()
        let field = app.textFields["videoLink"]
        XCTAssertTrue(field.waitForExistence(timeout: 4))
        field.tap()
        field.typeText("https://youtu.be/M7lc1UVf-VE")
        app.buttons["addVideo"].tap()
        continueVideoIfNeeded()
        XCTAssertTrue(app.buttons["backingOptions"].waitForExistence(timeout: 5))
        capture("videoLinked")
        let play = app.buttons["playBacking"]
        let alert = app.alerts["넘김과 연습 안내"]
        let loaded = expectation(for: NSPredicate { _, _ in
            MainActor.assumeIsolated { play.isEnabled || alert.exists }
        }, evaluatedWith: app)
        wait(for: [loaded], timeout: 22)
        if !alert.exists {
            play.tap()
            let time = app.staticTexts["mediaTime"]
            let result = expectation(for: NSPredicate { _, _ in
                // Allow a full observation window between seeking to zero and
                // crossing the first mark. A one-second mark may pass before
                // XCTest receives its first post-tap accessibility snapshot.
                MainActor.assumeIsolated {
                    if alert.exists { return true }
                    return time.label.range(of: #"^0:(0[4-9]|[1-5][0-9])"#, options: .regularExpression) != nil
                }
            }, evaluatedWith: app)
            wait(for: [result], timeout: 20)
        }
        if alert.exists {
            capture("videoUnavailable")
            alert.buttons["확인"].tap()
            app.buttons["finishVideo"].tap()
            XCTAssertTrue(app.buttons["fullScreen"].waitForExistence(timeout: 4))
            XCTAssertFalse(app.webViews.firstMatch.exists)
            XCTAssertFalse(app.buttons["playBacking"].exists)
            return
        } else {
            capture("videoPlaying")
            print("YouTube first turn: " + app.staticTexts["mediaTime"].label)
            let record = app.buttons["recordTurns"]
            record.tap()
            XCTAssertTrue(app.staticTexts["10–13마디"].waitForExistence(timeout: 4))
            XCTAssertTrue(play.label.contains("일시정지"))
            XCTAssertTrue(app.buttons["finishRecording"].exists)
            app.buttons["rewind"].tap()
            XCTAssertTrue(app.staticTexts["1–9마디"].waitForExistence(timeout: 4))
            XCTAssertTrue(app.staticTexts["10–13마디"].waitForExistence(timeout: 18))
            capture("videoFollow")
        }
        app.buttons["finishVideo"].tap()
        XCTAssertTrue(app.buttons["fullScreen"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.webViews.firstMatch.exists)
        XCTAssertTrue(app.buttons["practiceMedia"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["recordTurns"].exists)
        app.buttons["rewind"].tap()
        play.tap()
        XCTAssertTrue(app.staticTexts["10–13마디"].waitForExistence(timeout: 18))
        capture("videoLocalClock")

        // Start a new process without the injection hook. Reopening the score must
        // neither request YouTube consent nor create a player, even if one was saved.
        app.terminate()
        app.launchEnvironment["TABTURN_TEST_IMPORT"] = nil
        app.launch()
        let saved = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "수평선 · back number,")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 10))
        XCTAssertTrue(saved.label.contains("넘김 기록"))
        saved.tap()
        XCTAssertTrue(play.waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["1–9마디"].exists)
        XCTAssertEqual(app.staticTexts["mediaTime"].label, "0:00.0")
        XCTAssertFalse(app.webViews.firstMatch.exists)
        XCTAssertFalse(app.buttons["allowYouTube"].exists)
        play.tap()
        XCTAssertTrue(app.staticTexts["10–13마디"].waitForExistence(timeout: 18))
        XCTAssertFalse(app.webViews.firstMatch.exists)
        capture("scoreOnlyAfterVideoRelaunch")
        app.buttons["practiceMedia"].tap()
        let video = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'backing.' AND label CONTAINS 'YouTube'")).firstMatch
        XCTAssertTrue(video.waitForExistence(timeout: 5))
        if !video.isHittable { app.swipeUp() }
        video.tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["recordTurns"].exists)
        app.buttons["finishVideo"].tap()
        XCTAssertTrue(app.buttons["practiceMedia"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.webViews.firstMatch.exists)
        XCTAssertFalse(button.exists, "A saved take already offers practice in the player.")
        app.buttons["practiceMedia"].tap()
        app.buttons["disconnect"].tap()
        XCTAssertTrue(app.buttons["playBacking"].waitForNonExistence(timeout: 4))
        XCTAssertFalse(app.buttons["autoTurn"].exists)
    }

    /// In short windows the previous YouTube choice may be the only realized
    /// row in the saved section. Scroll the list before querying a lower row.
    private func savedMR(_ file: URL) -> XCUIElement {
        XCTAssertTrue(app.navigationBars["넘김과 연습"].waitForExistence(timeout: 6))
        let match = NSPredicate(format: "identifier BEGINSWITH 'backing.' AND label CONTAINS %@",
                                file.deletingPathExtension().lastPathComponent)
        let track = app.buttons.matching(match).firstMatch
        for _ in 0..<3 {
            if track.exists && track.isHittable { return track }
            app.swipeUp()
        }
        XCTAssertTrue(track.waitForExistence(timeout: 3))
        XCTAssertTrue(track.isHittable)
        return track
    }

    func testRecordRealAudioThenRewindAndFollowSavedTurn() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Practice-\(UUID()).wav")
        try Self.testTone().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        app.launchEnvironment["TABTURN_TEST_AUDIO"] = file.path
        openReader()
        useTwoRows()
        app.buttons["backing"].tap()
        let track = savedMR(file)
        capture("backingPicker")
        track.tap()
        let record = app.buttons["recordTurns"]
        XCTAssertTrue(record.waitForExistence(timeout: 4))
        XCTAssertFalse(record.isEnabled)
        let play = app.buttons["playBacking"]
        play.tap()
        let clock = app.staticTexts["mediaTime"]
        let moving = expectation(for: NSPredicate(format: "label BEGINSWITH '0:0' AND NOT (label BEGINSWITH '0:00')"), evaluatedWith: clock)
        wait(for: [moving], timeout: 8)
        record.tap()
        XCTAssertTrue(app.staticTexts["10–13마디"].waitForExistence(timeout: 4))
        capture("recording")
        app.buttons["finishRecording"].tap()
        play.tap()
        app.buttons["backingOptions"].tap()
        let save = app.buttons["saveTiming"]
        XCTAssertTrue(save.waitForExistence(timeout: 4))
        capture("timing")
        app.switches["linkedSeek"].firstMatch.switches.firstMatch.tap()
        save.tap()
        app.buttons["rewind"].tap()
        XCTAssertTrue(app.staticTexts["1–9마디"].waitForExistence(timeout: 4))
        play.tap()
        XCTAssertTrue(app.staticTexts["10–13마디"].waitForExistence(timeout: 12))
        capture("audioFollow")
        app.buttons["backTen"].tap()
        XCTAssertTrue(app.staticTexts["1–9마디"].waitForExistence(timeout: 4))
        play.tap()
        app.buttons["rewind"].tap()
        app.buttons["next"].tap()
        XCTAssertNotEqual(clock.label, "0:00.0")
        app.buttons["mediaRate"].tap()
        app.buttons["0.75배"].tap()
        capture("linkedSeek")
    }

    private func openGeneratedScore(rhythmic: Bool, visible: Int, method: String? = nil) throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let name = UUID().uuidString
        let folder = FileManager.default.temporaryDirectory
        let file = folder.appendingPathComponent("Line-\(name).wav")
        let pdf = folder.appendingPathComponent("Score-\(name).pdf")
        defer { try? FileManager.default.removeItem(at: file); try? FileManager.default.removeItem(at: pdf) }
        try Self.testTone(rhythmic: rhythmic).write(to: file)
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 120)).writePDF(to: pdf) { context in
            for (index, count) in [4, 5, 4, 3].enumerated() {
                context.beginPage()
                let ink = context.cgContext
                ("\(index + 1)" as NSString).draw(at: CGPoint(x: 22, y: 13),
                                                 withAttributes: [.font: UIFont.systemFont(ofSize: 15)])
                for rule in 0..<5 { ink.fill(CGRect(x: 20, y: 45 + rule * 7, width: 360, height: 1)) }
                for measure in 1...count {
                    let x = 20 + 360 * measure / count
                    ink.fill(CGRect(x: x - 1, y: 45, width: 1, height: 29))
                    ink.fill(CGRect(x: x - 360 / count / 2, y: 57, width: 9, height: 4))
                }
            }
        }
        app.launchEnvironment["TABTURN_TEST_OPEN_PDF"] = pdf.path
        app.launchEnvironment["TABTURN_TEST_AUDIO"] = file.path
        app.launchArguments = ["-editorGuideSeen", "YES", "-scanNoticeSeen", "YES", "-importRowLimit", String(visible)]
        app.launchArguments += ["-matchNewMR", "YES"] // The old preference must not start an analysis.
        app.launch()
        XCTAssertTrue(app.buttons["backing"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["editorCancel"].exists)
        app.buttons["backing"].tap()
        if method == "line" {
            app.segmentedControls["recordUnit"].buttons["줄마다"].tap()
            capture("method_line")
        } else if let method {
            let choice = app.buttons["method." + method]
            XCTAssertTrue(choice.waitForExistence(timeout: 4))
            choice.tap()
            capture("method_" + method)
        }
        let track = savedMR(file)
        track.tap()
    }

    func testChooseFirstLineBeforePlayingAndFollowTwoRowsOnOneScreen() throws {
        try openGeneratedScore(rhythmic: true, visible: 2, method: "firstLine")
        let play = app.buttons["playBacking"]
        let finish = app.buttons["finishFirstLine"]
        XCTAssertTrue(finish.waitForExistence(timeout: 4))
        XCTAssertFalse(finish.isEnabled)
        XCTAssertFalse(app.buttons["automaticTurns"].exists)
        XCTAssertFalse(app.buttons["recordTurns"].exists)
        let clock = app.staticTexts["mediaTime"]
        let started = expectation(for: NSPredicate(format: "label MATCHES '0:0[3-9].*'"), evaluatedWith: clock)
        play.tap()
        wait(for: [started], timeout: 8)
        capture("measureFirst")
        finish.tap()
        XCTAssertTrue(app.staticTexts["timingProgress"].waitForExistence(timeout: 3))
        XCTAssertTrue(play.label.contains("일시정지"))
        XCTAssertFalse(finish.exists)
        capture("measuredFirst")
        let next = app.staticTexts["timingProgress"]
        let advanced = expectation(for: NSPredicate(format: "label CONTAINS '3번째 줄'"), evaluatedWith: next)
        wait(for: [advanced], timeout: 12)
        capture("followThird")
        play.tap()
        app.buttons["rewind"].tap()
        XCTAssertFalse(finish.exists)
        deleteCurrentTestImport()
    }

    func testHalfSpeedClosesTheMenuAndDoublesScreenTimeWithoutMovingTheRecording() throws {
        try openGeneratedScore(rhythmic: false, visible: 1)
        let play = app.buttons["playBacking"]
        let clock = app.staticTexts["mediaTime"]
        let readout = app.descendants(matching: .any)["screenTiming"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        let started = expectation(for: NSPredicate(format: "label MATCHES '0:0[3-9].*'"), evaluatedWith: clock)
        play.tap()
        wait(for: [started], timeout: 9)
        play.tap()
        app.buttons["recordTurns"].tap()
        app.buttons["rewind"].tap()
        XCTAssertTrue(app.staticTexts["원본 1쪽"].waitForExistence(timeout: 4))
        XCTAssertTrue(readout.waitForExistence(timeout: 4))
        func duration() throws -> Double {
            let text = readout.label
            let number = try XCTUnwrap(text.range(of: #"[0-9]+([.,][0-9]+)?(?=초)"#,
                                                  options: .regularExpression), text)
            return try XCTUnwrap(Double(text[number].replacingOccurrences(of: ",", with: ".")))
        }
        let normal = try duration()
        XCTAssertGreaterThan(normal, 2)
        capture("normalScreenTime")
        app.buttons["mediaRate"].tap()
        let half = app.buttons["0.5배"]
        XCTAssertTrue(half.waitForExistence(timeout: 4))
        half.tap()
        XCTAssertTrue(half.waitForNonExistence(timeout: 5))
        XCTAssertEqual(try duration(), normal * 2, accuracy: 0.11)
        XCTAssertEqual(clock.label, "0:00.0")
        XCTAssertTrue(app.staticTexts["원본 1쪽"].exists)
        capture("halfScreenTime")
        app.buttons["mediaRate"].tap()
        app.buttons["1배"].tap()
        XCTAssertTrue(half.waitForNonExistence(timeout: 5))
        XCTAssertEqual(try duration(), normal, accuracy: 0.01)
    }

    func testOneButtonRecordsConsecutiveTurnsAndReplaysWithoutSetup() throws {
        try openGeneratedScore(rhythmic: false, visible: 1)
        let record = app.buttons["recordTurns"]
        let play = app.buttons["playBacking"]
        let clock = app.staticTexts["mediaTime"]
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["원본 1쪽"].exists)
        let started = expectation(for: NSPredicate(format: "label MATCHES '0:0[2-9].*'"), evaluatedWith: clock)
        play.tap()
        wait(for: [started], timeout: 8)
        capture("beforeOneTap")
        record.tap()
        XCTAssertTrue(app.staticTexts["원본 2쪽"].waitForExistence(timeout: 2))
        XCTAssertTrue(play.label.contains("일시정지"))
        XCTAssertFalse(app.buttons["saveTiming"].exists)
        capture("firstOneTap")
        let later = expectation(for: NSPredicate(format: "label MATCHES '0:0[6-9].*|0:1[0-9].*'"), evaluatedWith: clock)
        wait(for: [later], timeout: 9)
        record.tap()
        XCTAssertTrue(app.staticTexts["원본 3쪽"].waitForExistence(timeout: 2))
        XCTAssertTrue(play.label.contains("일시정지"))
        capture("secondOneTap")
        play.tap()
        app.buttons["rewind"].tap()
        XCTAssertTrue(app.staticTexts["원본 1쪽"].waitForExistence(timeout: 2))
        play.tap()
        XCTAssertTrue(app.staticTexts["원본 2쪽"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["원본 3쪽"].waitForExistence(timeout: 10))
        play.tap()
        app.buttons["backingOptions"].tap()
        revealRecordedTime(1)
        revealRecordedTime(2)
        XCTAssertFalse(app.descendants(matching: .any)["rowTime.3"].firstMatch.exists)
        capture("bothTurnsSaved")
        app.buttons["취소"].firstMatch.tap()
        app.buttons["songs"].tap()
        app.buttons["deleteScore"].tap()
        app.buttons.matching(identifier: "confirmDelete").firstMatch.tap()
        XCTAssertTrue(app.buttons["importPDF"].waitForExistence(timeout: 5))
    }

    func testOnlyRecordedTurnsDriveARhythmicTrackInLandscapeAndHoldTheLastPage() throws {
        try openGeneratedScore(rhythmic: true, visible: 1)
        XCTAssertFalse(app.buttons["automaticTurns"].exists)
        defer { XCUIDevice.shared.orientation = .portrait }
        let paper = app.images["paper"]
        let initialWidth = paper.frame.width
        XCUIDevice.shared.orientation = .landscapeLeft
        let record = app.buttons["recordTurns"]
        let play = app.buttons["playBacking"]
        let finish = app.buttons["finishRecording"]
        let clock = app.staticTexts["mediaTime"]
        XCTAssertTrue(record.waitForExistence(timeout: 4))
        XCTAssertFalse(record.isEnabled)
        let started = expectation(for: NSPredicate(format: "label MATCHES '0:0[3-8].*'"), evaluatedWith: clock)
        play.tap()
        wait(for: [started], timeout: 8)
        XCTAssertTrue(app.staticTexts["원본 1쪽"].exists)
        let scrubber = app.sliders["mediaScrub"]
        let originalWidth = scrubber.frame.width
        XCTAssertGreaterThan(originalWidth, 80)
        for page in 2...4 {
            XCTAssertTrue(record.isHittable)
            record.tap()
            XCTAssertTrue(app.staticTexts["원본 \(page)쪽"].waitForExistence(timeout: 2))
            XCTAssertTrue(finish.isHittable)
            XCTAssertTrue(play.label.contains("일시정지"))
            XCTAssertFalse(app.alerts["넘김과 연습 안내"].exists)
            XCTAssertEqual(scrubber.frame.width, originalWidth, accuracy: 1)
            capture("landscapeRecord\(page)")
        }
        XCTAssertFalse(record.isEnabled)
        play.tap()
        finish.tap()
        XCTAssertTrue(finish.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["원본 4쪽"].exists)
        XCTAssertFalse(record.isEnabled)
        app.buttons["rewind"].tap()
        XCTAssertTrue(app.staticTexts["원본 1쪽"].waitForExistence(timeout: 3))
        XCTAssertFalse(record.isEnabled)
        // Wait for the actual reader layout. In a folded window its width may
        // stay unchanged even when the device reports a different orientation.
        let songs = app.buttons["songs"]
        let restored = expectation(for: NSPredicate { _, _ in
            MainActor.assumeIsolated { abs(paper.frame.width - initialWidth) < 1 && songs.isHittable }
        }, evaluatedWith: paper)
        XCUIDevice.shared.orientation = .portrait
        wait(for: [restored], timeout: 8)
        songs.tap()
        app.buttons["deleteScore"].tap()
        app.buttons.matching(identifier: "confirmDelete").firstMatch.tap()
        XCTAssertTrue(app.buttons["importPDF"].waitForExistence(timeout: 5))
    }

    func testLineButtonKeepsThePageForTheSecondRowAndReplaysThirdRow() throws {
        try openGeneratedScore(rhythmic: true, visible: 2, method: "line")
        let record = app.buttons["recordTurns"]
        let play = app.buttons["playBacking"]
        let paper = app.images["paper"]
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        XCTAssertEqual(paper.value as? String, "현재 1번째 줄")
        let firstPage = paper.label
        let started = expectation(for: NSPredicate(format: "label MATCHES '0:0[2-9].*'"), evaluatedWith: app.staticTexts["mediaTime"])
        play.tap()
        wait(for: [started], timeout: 8)
        record.tap()
        XCTAssertEqual(paper.value as? String, "현재 2번째 줄")
        XCTAssertEqual(paper.label, firstPage)
        XCTAssertTrue(app.descendants(matching: .any)["screenTiming"].firstMatch.waitForExistence(timeout: 3))
        capture("secondLineSamePage")
        let later = expectation(for: NSPredicate(format: "label MATCHES '0:0[6-9].*|0:1[0-9].*'"), evaluatedWith: app.staticTexts["mediaTime"])
        wait(for: [later], timeout: 9)
        record.tap()
        XCTAssertEqual(paper.value as? String, "현재 3번째 줄")
        XCTAssertNotEqual(paper.label, firstPage)
        XCTAssertTrue(play.label.contains("일시정지"))
        capture("thirdLineTurn")
        play.tap()
        app.buttons["rewind"].tap()
        XCTAssertEqual(paper.value as? String, "현재 1번째 줄")
        let replay = expectation(for: NSPredicate(format: "value == '현재 3번째 줄'"), evaluatedWith: paper)
        play.tap()
        wait(for: [replay], timeout: 13)
        play.tap()
        app.buttons["backingOptions"].tap()
        revealRecordedTime(1)
        revealRecordedTime(2)
        XCTAssertFalse(app.descendants(matching: .any)["rowTime.3"].firstMatch.exists)
        capture("recordedLines")
        app.buttons["취소"].firstMatch.tap()
        deleteCurrentTestImport()
    }

    func testPulseAndOldPreferenceDoNotTurnAnUntimedBacking() throws {
        try openGeneratedScore(rhythmic: true, visible: 1)
        let play = app.buttons["playBacking"]
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["automaticTurns"].exists)
        XCTAssertFalse(app.buttons["finishFirstLine"].exists)
        let clock = app.staticTexts["mediaTime"]
        play.tap()
        let afterOldTurn = expectation(for: NSPredicate(format: "label MATCHES '0:1[1-9].*'"), evaluatedWith: clock)
        wait(for: [afterOldTurn], timeout: 17)
        XCTAssertTrue(app.staticTexts["원본 1쪽"].exists)
        XCTAssertFalse(app.buttons["finishRecording"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["screenTiming"].firstMatch.exists)
        capture("noUnrequestedTurn")
        app.buttons["recordTurns"].tap()
        XCTAssertTrue(app.staticTexts["원본 2쪽"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["finishRecording"].exists)
        play.tap()
        deleteCurrentTestImport()
    }

    func testChangeModeDraftAndCancelDoNotRetireThePlayersFirstLine() throws {
        try openGeneratedScore(rhythmic: false, visible: 1, method: "firstLine")
        let play = app.buttons["playBacking"]
        let end = app.buttons["finishFirstLine"]
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        let started = expectation(for: NSPredicate(format: "label MATCHES '0:0[3-9].*'"), evaluatedWith: app.staticTexts["mediaTime"])
        play.tap()
        wait(for: [started], timeout: 8)
        end.tap()
        play.tap()
        XCTAssertTrue(app.staticTexts["원본 2쪽"].waitForExistence(timeout: 3))
        app.buttons["backingOptions"].tap()
        let direct = app.buttons["method.screen"]
        XCTAssertTrue(direct.waitForExistence(timeout: 3))
        capture("firstLineSummary")
        direct.tap()
        app.buttons["취소"].firstMatch.tap()
        XCTAssertTrue(app.buttons["remeasureLine"].waitForExistence(timeout: 3))
        app.buttons["backingOptions"].tap()
        direct.tap()
        app.buttons["saveTiming"].tap()
        XCTAssertTrue(app.buttons["recordTurns"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["원본 1쪽"].exists)
        app.buttons["backingOptions"].tap()
        revealRecordedTime(1)
        app.buttons["취소"].firstMatch.tap()
        deleteCurrentTestImport()
    }

    func testOptionalIntroAndRemeasureCanBeCancelledWithRewind() throws {
        try openGeneratedScore(rhythmic: false, visible: 1, method: "firstLine")
        let play = app.buttons["playBacking"]
        let end = app.buttons["finishFirstLine"]
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        let clock = app.staticTexts["mediaTime"]
        let opening = expectation(for: NSPredicate(format: "label MATCHES '0:0[2-9].*'"), evaluatedWith: clock)
        play.tap()
        wait(for: [opening], timeout: 7)
        app.buttons["firstLineHere"].tap()
        let elapsed = expectation(for: NSPredicate(format: "label MATCHES '0:0[6-9].*|0:1[0-9].*'"), evaluatedWith: clock)
        wait(for: [elapsed], timeout: 8)
        end.tap()
        play.tap()
        XCTAssertTrue(app.staticTexts["원본 2쪽"].waitForExistence(timeout: 3))
        let redo = app.buttons["remeasureLine"]
        XCTAssertTrue(redo.exists)
        redo.tap()
        XCTAssertTrue(end.waitForExistence(timeout: 4))
        XCTAssertTrue(play.label.contains("일시정지"))
        play.tap()
        app.buttons["rewind"].tap()
        XCTAssertTrue(redo.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["원본 1쪽"].exists)
        deleteCurrentTestImport()
    }

    func testVideoConsentBackAndSearchStayInTheOriginalFlow() {
        app.launchArguments += ["-youTubePrivacyV1", "NO"]
        openReader()
        app.buttons["backing"].tap()
        app.buttons["method.firstLine"].tap()
        app.buttons["videoSearch"].tap()
        XCTAssertTrue(app.buttons["allowYouTube"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.sheets.count, 0)
        XCTAssertFalse(app.webViews.firstMatch.exists)
        capture("noticeInNavigation")
        app.buttons["allowYouTube"].tap()
        XCTAssertTrue(app.textFields["videoQuery"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.sheets.count, 0)
        XCTAssertFalse(app.webViews.firstMatch.exists)
        capture("searchInNavigation")
        app.buttons["closeVideoSearch"].tap()
        XCTAssertTrue(app.buttons["method.firstLine"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["method.firstLine"].isSelected)
        XCTAssertFalse(app.buttons["allowYouTube"].exists)
        app.buttons["닫기"].tap()
        XCTAssertTrue(app.buttons["backing"].waitForExistence(timeout: 4))
    }

    private func revealRecordedTime(_ visit: Int) {
        let control = app.descendants(matching: .any)["rowTime.\(visit)"].firstMatch
        XCTAssertTrue(app.buttons["saveTiming"].waitForExistence(timeout: 4))
        if !control.exists || !control.isHittable { app.swipeUp() }
        XCTAssertTrue(control.waitForExistence(timeout: 4))
    }

    func testTapWhileListeningThenReplayWithOneRowInsteadOfTwo() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Tap-\(UUID()).wav")
        try Self.testTone().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        app.launchEnvironment["TABTURN_TEST_AUDIO"] = file.path
        openReader()
        useTwoRows()
        app.buttons["backing"].tap()
        let track = savedMR(file)
        track.tap()
        let play = app.buttons["playBacking"]
        XCTAssertTrue(play.waitForExistence(timeout: 4))
        let clock = app.staticTexts["mediaTime"]
        let elapsed = expectation(for: NSPredicate(format: "label MATCHES '0:0[4-9].*'"), evaluatedWith: clock)
        play.tap()
        wait(for: [elapsed], timeout: 10)
        let paper = app.images["paper"]
        paper.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
        XCTAssertTrue(app.staticTexts["10–13마디"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["finishRecording"].exists, "악보 탐색과 시간 기록은 구분합니다.")
        app.buttons["previous"].tap()
        XCTAssertTrue(app.staticTexts["1–9마디"].waitForExistence(timeout: 3))
        app.buttons["recordTurns"].tap()
        XCTAssertTrue(app.staticTexts["10–13마디"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["finishRecording"].exists)
        capture("tapRecording")
        play.tap()
        app.buttons["rewind"].tap()
        XCTAssertTrue(app.buttons["recordTurns"].label.contains("기록"))
        app.buttons["layout"].tap()
        app.buttons["rowLimit.1"].tap()
        app.buttons["applyLayout"].tap()
        XCTAssertTrue(app.staticTexts["1–4마디"].waitForExistence(timeout: 3))
        play.tap()
        XCTAssertTrue(app.staticTexts["5–9마디"].waitForExistence(timeout: 6))
        capture("estimatedTurn")
        XCTAssertTrue(app.staticTexts["10–13마디"].waitForExistence(timeout: 6))
        play.tap()
        XCTAssertFalse(app.alerts["넘김과 연습 안내"].exists)
        app.buttons["backingOptions"].tap()
        revealRecordedTime(2)
        XCTAssertFalse(app.descendants(matching: .any)["rowTime.1"].firstMatch.exists)
        let estimated = app.descendants(matching: .any)["estimatedTime.1"].firstMatch
        XCTAssertTrue(estimated.waitForExistence(timeout: 3))
        capture("onlyMeasuredTime")
        let increment = app.buttons["estimatedTime.1-Increment"]
        XCTAssertTrue(increment.waitForExistence(timeout: 3))
        increment.tap()
        XCTAssertTrue(app.descendants(matching: .any)["rowTime.1"].firstMatch.waitForExistence(timeout: 3))
        app.buttons["saveTiming"].tap()
        app.buttons["backingOptions"].tap()
        revealRecordedTime(1)
        XCTAssertFalse(estimated.exists)
        capture("correctedEstimate")
    }

    func testLastMRCanBeRenamedReopenedAndRemovedWithoutDeletingScore() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Live-\(UUID()).wav")
        try Self.testTone().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        app.launchEnvironment["TABTURN_TEST_AUDIO"] = file.path
        openReader()
        app.buttons["backing"].tap()
        let track = savedMR(file)
        let id = track.identifier
        let more = app.buttons["backingMore." + id.dropFirst("backing.".count)]
        more.tap()
        app.buttons["renameBacking"].tap()
        let field = app.alerts.textFields.firstMatch
        field.tap()
        field.typeText("TakeTwo")
        app.buttons["저장"].firstMatch.tap()
        let renamed = app.buttons[id]
        let updatedName = app.buttons.matching(NSPredicate(
            format: "identifier == %@ AND label CONTAINS %@", id, "TakeTwo"
        )).firstMatch
        XCTAssertTrue(updatedName.waitForExistence(timeout: 5))
        XCTAssertTrue(renamed.label.contains("TakeTwo"))
        renamed.tap()
        XCTAssertTrue(app.staticTexts["currentBacking"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["currentBacking"].label.contains("TakeTwo"))
        capture("segno-mr")
        app.buttons["libraryBack"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "수평선 · back number,")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("MR"))
        row.tap()
        XCTAssertFalse(app.buttons["playBacking"].exists)
        app.buttons["backing"].tap()
        XCTAssertTrue(renamed.waitForExistence(timeout: 5))
        XCTAssertTrue(renamed.label.contains("지난번 사용"))
        capture("segno-last-mr")
        renamed.swipeLeft()
        app.buttons["removeBacking"].firstMatch.tap()
        app.buttons["취소"].firstMatch.tap()
        XCTAssertTrue(renamed.exists)
        more.tap()
        app.buttons["deleteBacking"].tap()
        app.buttons.matching(identifier: "confirmDeleteBacking").firstMatch.tap()
        XCTAssertTrue(renamed.waitForNonExistence(timeout: 5))
        app.buttons["닫기"].tap()
        XCTAssertTrue(app.images["paper"].waitForExistence(timeout: 5))
    }

    // Either a steady tone or an original 120 BPM track with one second of silence.
    private static func testTone(rhythmic: Bool = false) -> Data {
        let frames = 8_000 * (rhythmic ? 33 : 20)
        var wav = Data("RIFF".utf8)
        func number(_ value: Int, bytes: Int) {
            for index in 0..<bytes { wav.append(UInt8(truncatingIfNeeded: value >> (8 * index))) }
        }
        number(36 + frames, bytes: 4)
        wav.append(Data("WAVEfmt ".utf8))
        number(16, bytes: 4)
        number(1, bytes: 2)
        number(1, bytes: 2)
        number(8000, bytes: 4)
        number(8000, bytes: 4)
        number(1, bytes: 2)
        number(8, bytes: 2)
        wav.append(Data("data".utf8))
        number(frames, bytes: 4)
        if rhythmic {
            for i in 0..<frames {
                let sample = i - 8_000
                let phase = Double(sample % 4000) / 8000
                let level = (sample / 4000).isMultiple(of: 4) ? 94.0 : 60.0
                wav.append(sample < 0 ? 128 : UInt8(128 + level * exp(-phase * 32) * sin(phase * 2 * .pi * 180)))
            }
        } else {
            wav.append(contentsOf: (0..<frames).map { UInt8(128 + 2 * sin(Double($0) * 0.15)) })
        }
        return wav
    }

    func testFirstCopyShowsOnlyTheEditorTutorial() {
        app.launchArguments = ["-editorGuideSeen", "NO", "-scanNoticeSeen", "NO"]
        openReader()
        app.buttons["songs"].tap()
        app.buttons["editCopy"].tap()
        let guide = app.buttons["guideDone"]
        XCTAssertTrue(guide.waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["scanReviewNotice"].exists)
        guide.tap()
        XCTAssertTrue(app.buttons["suggestRows"].waitForExistence(timeout: 4))
        deleteCurrentTestImport()
    }

    func testSuggestEditAndRepeatRowsOnCopy() {
        openReader()
        app.buttons["songs"].tap()
        app.buttons["editCopy"].tap()
        let guide = app.buttons["guideDone"]
        if guide.waitForExistence(timeout: 2) { guide.tap() }
        let convert = app.buttons["suggestRows"]
        XCTAssertTrue(convert.waitForExistence(timeout: 4))
        convert.tap()
        let rows = app.staticTexts["editorCount"]
        let before = rows.label
        XCTAssertTrue(before.contains("줄"))
        capture("rowBoundary")
        app.buttons["repeatRows"].tap()
        app.buttons["findRepeats"].tap()
        let summary = app.staticTexts["readingSummary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 30))
        XCTAssertEqual(summary.label, "다시 연주하는 줄 2개 · 쉬는 줄 3개")
        capture("signsRead")
        app.buttons["order.2"].tap()
        app.buttons["toggleRest"].tap()
        XCTAssertEqual(summary.label, "다시 연주하는 줄 2개 · 쉬는 줄 2개")
        app.buttons["toggleRest"].tap()
        capture("restRow")
        app.buttons["repeatRows"].tap()
        capture("repeatRange")
        app.buttons["insertRepeat"].tap()
        XCTAssertNotEqual(rows.label, before)
        let count = rows.label
        app.buttons["editorSave"].tap()
        XCTAssertTrue(app.buttons["layout"].waitForExistence(timeout: 4))
        capture("rowReading")
        app.buttons["songs"].tap()
        app.buttons["editScore"].tap()
        XCTAssertTrue(rows.waitForExistence(timeout: 3))
        XCTAssertEqual(rows.label, count)
        app.buttons["editorCancel"].tap()
        app.buttons["songs"].tap()
        app.buttons["deleteScore"].tap()
        app.buttons.matching(identifier: "confirmDelete").firstMatch.tap()
    }

    func testDraggingACardChangesTheFirstPageInPlayback() {
        openReader()
        app.buttons["songs"].tap()
        app.buttons["editCopy"].tap()
        let guide = app.buttons["guideDone"]
        if guide.waitForExistence(timeout: 3) { guide.tap() }
        let first = app.buttons["order.0"]
        let second = app.buttons["order.1"]
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        first.press(forDuration: 0.8, thenDragTo: second)
        let changed = NSPredicate(format: "label CONTAINS %@", "원본 2쪽")
        let moved = expectation(for: changed, evaluatedWith: first)
        wait(for: [moved], timeout: 4)
        capture("dragged")
        app.buttons["editorSave"].tap()
        XCTAssertTrue(app.staticTexts["원본 2쪽"].waitForExistence(timeout: 4))
        app.buttons["songs"].tap()
        app.buttons["deleteScore"].tap()
        app.buttons.matching(identifier: "confirmDelete").firstMatch.tap()
        XCTAssertTrue(app.buttons["importPDF"].waitForExistence(timeout: 4))
        capture("library")
    }

    func testJoinedPagesPreviewAndSaveAsOneTurn() {
        openReader()
        app.buttons["songs"].tap()
        app.buttons["editCopy"].tap()
        let guide = app.buttons["guideDone"]
        if guide.waitForExistence(timeout: 3) { guide.tap() }
        app.buttons["joinSlice"].tap()
        let paper = app.descendants(matching: .any)["editorPreview"].firstMatch
        XCTAssertTrue(paper.waitForExistence(timeout: 5))
        capture("joinedSources")
        for (boundary, value) in [("위 끝", 0.39), ("아래 끝", 0.68)] {
            let choice = app.buttons[boundary]
            if !choice.exists { app.buttons["조정할 경계"].tap() }
            choice.tap()
            paper.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: value)).tap()
        }
        capture("joinedCrop")
        app.buttons["editorPlayback"].tap()
        XCTAssertTrue(app.staticTexts["1 / 3쪽"].waitForExistence(timeout: 5))
        let preview = app.images["paper"].label
        XCTAssertTrue(preview.contains("1 + 2쪽"))
        capture("joinedPreview")
        app.buttons["next"].tap()
        XCTAssertTrue(app.staticTexts["원본 3쪽"].exists)
        app.buttons["closePlayback"].tap()
        app.buttons["duplicateSlice"].tap()
        app.buttons["editorSave"].tap()
        XCTAssertTrue(app.staticTexts["1 / 4쪽"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.images["paper"].label, preview)
        app.buttons["next"].tap()
        XCTAssertEqual(app.images["paper"].label, preview)
        capture("joinedSaved")
        app.buttons["songs"].tap()
        app.buttons["deleteScore"].tap()
        app.buttons.matching(identifier: "confirmDelete").firstMatch.tap()
        XCTAssertTrue(app.buttons["importPDF"].waitForExistence(timeout: 4))
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testRepeatDoesNotStartAnIndependentTimerAndSurvivesSettings() {
        openReader()
        let next = app.buttons["next"]
        next.tap()
        next.tap()
        XCTAssertTrue(app.staticTexts["38–45 → 22–29마디"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["autoTurn"].exists)
        app.buttons["settings"].tap()
        XCTAssertFalse(app.buttons["autoSettings"].exists)
        XCTAssertFalse(app.switches["matchNewMR"].firstMatch.exists)
        app.buttons["done"].tap()
        XCTAssertTrue(app.staticTexts["38–45 → 22–29마디"].waitForExistence(timeout: 4))
        next.tap()
        XCTAssertTrue(app.staticTexts["46–61마디"].exists)
        app.buttons["rewind"].tap()
        XCTAssertTrue(app.staticTexts["1–21마디"].exists)
    }

    func testCancelPDFPickerReturnsToSameMusic() {
        openReader()
        app.buttons["next"].tap()
        app.buttons["songs"].tap()
        app.buttons["importPDF"].tap()
        let cancel = app.descendants(matching: .button).matching(NSPredicate(format: "label IN %@", ["취소", "Cancel", "닫기", "Close"])).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 15))
        cancel.tap()
        XCTAssertTrue(app.staticTexts["22–37마디"].waitForExistence(timeout: 4))
    }

    // On a short window SwiftUI creates these rows only after scrolling.
    private func revealBinding(_ row: XCUIElement, towardBottom: Bool = true) {
        for _ in 0..<3 {
            if row.exists && row.isHittable && app.frame.insetBy(dx: 0, dy: 64).contains(row.frame) { return }
            if towardBottom { app.swipeUp(velocity: .slow) } else { app.swipeDown(velocity: .slow) }
        }
        XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 3))
    }

    /// The last row of the settings. It can't be tapped while every button has its default.
    private func resetButtons() {
        let reset = app.buttons["reset"]
        for _ in 0..<8 where !reset.exists || !reset.isHittable { app.swipeUp() }
        XCTAssertTrue(reset.waitForExistence(timeout: 3))
        guard reset.isEnabled else { return }
        reset.tap()
        // The system may list one button of an alert twice.
        let confirm = app.alerts.buttons["초기화"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 4))
        confirm.tap()
        XCTAssertTrue(reset.wait(for: \.isEnabled, toEqual: false, timeout: 4))
    }

    func testPlaybackShortcutWithoutABackingNeverStartsAPrintedTempo() {
        openReader()
        let settings = app.buttons["settings"]
        settings.tap()
        revealBinding(app.buttons["binding.right"])
        app.buttons["binding.right"].tap()
        app.buttons["action.반주 재생 / 일시정지"].tap()
        app.buttons["done"].tap()
        app.buttons["next"].tap()
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertTrue(app.staticTexts["22–37마디"].exists)
        XCTAssertFalse(app.buttons["autoTurn"].exists)
        settings.tap()
        resetButtons()
        app.buttons["done"].tap()
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertTrue(app.staticTexts["38–45 → 22–29마디"].waitForExistence(timeout: 3))
    }

    func testEditCopyReorderAndReadSavedSlices() {
        openReader()
        app.buttons["songs"].tap()
        let copy = app.buttons["editCopy"]
        XCTAssertTrue(copy.waitForExistence(timeout: 3))
        copy.tap()
        let guide = app.buttons["guideDone"]
        if guide.waitForExistence(timeout: 3) {
            capture("firstGuide")
            guide.tap()
        }
        let split = app.buttons["splitSlice"]
        XCTAssertTrue(split.waitForExistence(timeout: 5))
        app.buttons["editorHelp"].tap()
        XCTAssertTrue(guide.waitForExistence(timeout: 4))
        capture("openedGuide")
        guide.tap()
        let title = app.textFields["editorTitle"]
        let marker = String(UUID().uuidString.prefix(6))
        title.tap()
        title.typeText(marker + "\n")
        capture("editOriginal")
        split.tap()
        app.buttons["order.0"].tap()
        app.buttons["duplicateSlice"].tap()
        app.buttons["order.1"].tap()
        app.buttons["moveLater"].tap()
        capture("editRepeat")
        app.buttons["editorSave"].tap()
        XCTAssertTrue(app.staticTexts["1 / 6쪽"].waitForExistence(timeout: 3))
        let copyID = app.staticTexts["원본 1쪽 · 0–50%"].identifier
        XCTAssertTrue(copyID.hasPrefix("score."))
        let next = app.buttons["next"]
        capture("topHalf")
        next.tap()
        XCTAssertTrue(app.staticTexts["원본 1쪽 · 50–100%"].exists)
        capture("bottomHalf")
        next.tap()
        XCTAssertTrue(app.staticTexts["원본 1쪽 · 0–50%"].exists)
        capture("topRepeated")
        app.terminate()
        app.launch()
        // Reopen from the personal library and verify the same saved copy.
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", marker)).firstMatch.tap()
        XCTAssertTrue(app.staticTexts[copyID].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["1 / 6쪽"].waitForExistence(timeout: 3))
        app.buttons["songs"].tap()
        app.buttons["editScore"].tap()
        XCTAssertTrue(split.waitForExistence(timeout: 4))
        capture("reopen")
        app.buttons["editorCancel"].tap()
        XCTAssertTrue(app.staticTexts[copyID].waitForExistence(timeout: 3))
        app.buttons["songs"].tap()
        app.buttons["deleteScore"].tap()
        app.buttons.matching(identifier: "confirmDelete").firstMatch.tap()
        XCTAssertTrue(app.buttons["importPDF"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["open." + copyID.dropFirst(6)].exists)
        openHorizon()
    }

    func testRemappingVolumeAndKeyboardSurvivesRelaunch() {
        openReader()
        let settings = app.buttons["settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 2))
        settings.tap()
        resetButtons()
        defer {
            if !app.buttons["done"].exists { settings.tap() }
            resetButtons()
            app.buttons["done"].tap()
        }
        let louder = app.buttons["binding.volumeUp"]
        let quieter = app.buttons["binding.volumeDown"]
        let right = app.buttons["binding.right"]
        let volume = app.switches["volumeEnabled"].firstMatch
        capture("settings")
        XCTAssertFalse(louder.exists)
        app.swipeUp()
        volume.switches.firstMatch.tap()
        XCTAssertEqual(volume.value as? String, "1")
        revealBinding(louder)
        louder.tap()
        app.buttons["action.이전 쪽"].tap()
        revealBinding(quieter)
        quieter.tap()
        app.buttons["action.다음 쪽"].tap()
        revealBinding(right, towardBottom: false)
        right.tap()
        app.buttons["action.이전 쪽"].tap()
        app.buttons["done"].tap()
        app.terminate()
        app.launch()
        openHorizon()
        app.buttons["next"].tap()
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertTrue(app.staticTexts["1–21마디"].waitForExistence(timeout: 2))
        settings.tap()
        app.swipeUp()
        revealBinding(quieter)
        XCTAssertEqual(louder.value as? String, "이전 쪽")
        XCTAssertEqual(quieter.value as? String, "다음 쪽")
        capture("remapped")
        resetButtons()
        app.buttons["done"].tap()
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertTrue(app.staticTexts["22–37마디"].waitForExistence(timeout: 2))
    }

    func testForwardOnlyThroughTheReturnAndStopAtLastPage() {
        openReader()
        let next = app.buttons["next"]
        XCTAssertFalse(app.buttons["previous"].isEnabled)
        capture("first")
        next.tap()
        capture("firstEnding")
        next.tap()
        XCTAssertTrue(app.staticTexts["38–45 → 22–29마디"].exists)
        capture("return")
        next.tap()
        XCTAssertTrue(app.staticTexts["46–61마디"].exists)
        capture("secondEnding")
        next.tap()
        XCTAssertFalse(next.isEnabled)
        capture("end")
    }

    func testRotatingAtTheRepeatKeepsTheSecondPass() {
        openReader()
        let next = app.buttons["next"]
        next.tap()
        next.tap()
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        XCTAssertTrue(app.staticTexts["38–45마디"].waitForExistence(timeout: 3))
        capture("wide")
        next.tap()
        XCTAssertTrue(app.staticTexts["22–29마디"].exists)
        capture("wideRepeat")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.staticTexts["38–45 → 22–29마디"].waitForExistence(timeout: 3))
        next.tap()
        XCTAssertTrue(app.staticTexts["46–61마디"].exists)
    }

    func testPedalKeysTurnOnePageAtATime() {
        openReader()
        // On iOS, Xcode's keyboard sender maps these symbols to HID 0x4e, 0x4b and 0x28.
        // The macOS function-key strings in .pageDown/.pageUp/.return emit no HID events.
        let pageDown = XCUIKeyboardKey(rawValue: "⇟")
        let pageUp = XCUIKeyboardKey(rawValue: "⇞")
        let enter = XCUIKeyboardKey(rawValue: "\n")
        let transitions: [(XCUIKeyboardKey, String)] = [
            (.rightArrow, "22–37마디"), (pageDown, "38–45 → 22–29마디"),
            (pageUp, "22–37마디"), (.leftArrow, "1–21마디"),
            (.downArrow, "22–37마디"), (.space, "38–45 → 22–29마디"),
            (enter, "46–61마디"), (.upArrow, "38–45 → 22–29마디")
        ]
        for (key, label) in transitions {
            app.typeKey(key, modifierFlags: [])
            XCTAssertTrue(app.staticTexts[label].waitForExistence(timeout: 2), "\(key): \(app.images["paper"].label)")
        }
        app.typeKey(.leftArrow, modifierFlags: [])
        app.typeKey(.leftArrow, modifierFlags: [])
        XCTAssertFalse(app.buttons["previous"].isEnabled)
    }

    /// Draws a score of four numbered pages, imports it and leaves it open.
    private func openDrawnScore(_ title: String) throws {
        let pdf = FileManager.default.temporaryDirectory.appending(path: title + ".pdf")
        defer { try? FileManager.default.removeItem(at: pdf) }
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 480)).writePDF(to: pdf) { context in
            for n in 1...4 {
                context.beginPage()
                ("\(n)" as NSString).draw(at: CGPoint(x: 24, y: 155), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 64)])
                for i in 0..<n { context.cgContext.fill(CGRect(x: 25 + i * 38, y: 264, width: 23, height: 23)) }
            }
        }
        app.terminate()
        app.launchArguments = ["-editorGuideSeen", "YES", "-scanNoticeSeen", "YES", "-importRowLimit", "1", "-remoteBindings", "{}"]
        app.launchEnvironment["TABTURN_TEST_OPEN_PDF"] = pdf.path
        app.launch()
        XCTAssertTrue(app.images["paper"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["songs"].wait(for: \.isEnabled, toEqual: true, timeout: 10))
    }

    /// The open score has no identifier in the menu. Choosing it only closes the menu.
    private func closeSongMenu(_ title: String) {
        app.buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch.tap()
        XCTAssertTrue(app.buttons["editScore"].waitForNonExistence(timeout: 5))
    }

    private func openRemoteMenu() {
        app.buttons["settings"].tap()
        let row = app.buttons["binding.right"]
        XCTAssertTrue(app.buttons["done"].waitForExistence(timeout: 5))
        for _ in 0..<8 where !(row.exists && row.isHittable) { app.swipeUp(velocity: .slow) }
        row.tap()
        XCTAssertTrue(app.buttons["action.다음 쪽"].waitForExistence(timeout: 5))
    }

    func testMenusBringNoKeyboardWhileTheSearchFieldStillDoes() throws {
        try openDrawnScore("Menu score")
        let keyboard = app.keyboards.firstMatch
        app.buttons["songs"].tap()
        XCTAssertTrue(app.buttons["editScore"].waitForExistence(timeout: 5))
        XCTAssertFalse(keyboard.waitForExistence(timeout: 3), "song menu")
        closeSongMenu("Menu score")
        app.buttons["libraryBack"].tap()
        let more = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'more.'")).firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        XCTAssertTrue(app.buttons["renameScore"].waitForExistence(timeout: 5))
        XCTAssertFalse(keyboard.waitForExistence(timeout: 3), "library menu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.09)).tap()
        XCTAssertTrue(app.buttons["renameScore"].waitForNonExistence(timeout: 5))
        openRemoteMenu()
        XCTAssertFalse(keyboard.waitForExistence(timeout: 3), "settings menu")
        app.buttons["action.다음 쪽"].tap()
        app.buttons["done"].tap()
        XCTAssertTrue(app.buttons["done"].waitForNonExistence(timeout: 5))
        app.textFields["scoreSearch"].tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
    }

    func testPedalKeepsTurningAfterMenusSettingsAndAnotherScore() throws {
        try openDrawnScore("First pedal")
        try openDrawnScore("Second pedal")
        func press(_ key: XCUIKeyboardKey, to page: Int, _ when: String) {
            app.typeKey(key, modifierFlags: [])
            let text = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "\(page) / ")).firstMatch
            XCTAssertTrue(text.waitForExistence(timeout: 3), "\(when): \(app.images["paper"].label)")
        }
        press(.rightArrow, to: 2, "opened")
        app.buttons["songs"].tap()
        XCTAssertTrue(app.buttons["editScore"].waitForExistence(timeout: 5))
        closeSongMenu("Second pedal")
        press(.rightArrow, to: 3, "after the menu")
        openRemoteMenu()
        app.buttons["action.이전 쪽"].tap()
        app.buttons["done"].tap()
        XCTAssertTrue(app.buttons["done"].waitForNonExistence(timeout: 5))
        press(.rightArrow, to: 2, "after settings, with another action")
        press(.space, to: 3, "after settings")
        app.buttons["layout"].tap()
        app.buttons["cancelLayout"].firstMatch.tap()
        press(.leftArrow, to: 2, "after the layout panel")
        app.buttons["songs"].tap()
        let other = app.buttons.matching(NSPredicate(format: "label == %@", "First pedal")).firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 5))
        other.tap()
        XCTAssertTrue(app.buttons["songs"].wait(for: \.label, toEqual: "곡 바꾸기, First pedal", timeout: 5))
        press(.space, to: 2, "in another score")
        openRemoteMenu()
        app.buttons["action.다음 쪽"].tap()
        app.buttons["done"].tap()
    }

    func testPedalTurnsAfterTheSpeedIsClosedAndTheDeviceIsTurned() throws {
        defer { XCUIDevice.shared.orientation = .portrait }
        try openDrawnScore("Turned pedal")
        func turnsOn(_ when: String) {
            // The number of screens depends on the way the device is held.
            let place = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[0-9]+ / [0-9]+쪽")).firstMatch
            XCTAssertTrue(place.waitForExistence(timeout: 5), when)
            let before = Int(place.label.prefix { $0.isNumber }) ?? 0
            app.typeKey(.rightArrow, modifierFlags: [])
            let after = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "\(before + 1) / ")).firstMatch
            XCTAssertTrue(after.waitForExistence(timeout: 3), "\(when): \(app.images["paper"].label)")
        }
        app.buttons["backing"].tap()
        XCTAssertTrue(app.buttons["useScore"].waitForExistence(timeout: 5))
        app.buttons["useScore"].tap()
        XCTAssertTrue(app.buttons["mediaRate"].waitForExistence(timeout: 5))
        app.buttons["mediaRate"].tap()
        let speed = app.buttons["0.75배"].firstMatch
        XCTAssertTrue(speed.waitForExistence(timeout: 5))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        XCTAssertTrue(speed.waitForNonExistence(timeout: 5))
        turnsOn("after closing the speed")
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            XCUIDevice.shared.orientation = orientation
            let app = self.app
            let turned = expectation(for: NSPredicate { _, _ in
                MainActor.assumeIsolated { (app.frame.width > app.frame.height) == orientation.isLandscape }
            }, evaluatedWith: app)
            wait(for: [turned], timeout: 10)
            turnsOn(orientation.isLandscape ? "in landscape" : "back in portrait")
        }
    }

    func testZoomedPanningDoesNotTurnButPedalResetsZoom() {
        openReader()
        let paper = app.images["paper"]
        let width = paper.frame.width
        paper.pinch(withScale: 2, velocity: 3)
        XCTAssertGreaterThan(paper.frame.width, width)
        capture("zoomed")
        app.swipeLeft()
        XCTAssertTrue(app.staticTexts["1–21마디"].exists)
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertTrue(app.staticTexts["22–37마디"].waitForExistence(timeout: 2))
        XCTAssertEqual(paper.frame.width, width, accuracy: 1)
    }

    func testStartWithSongMenuTouchSwipeAndRewind() {
        openReader()
        app.buttons["songs"].tap()
        let start = app.buttons["시작 · 가호"]
        XCTAssertTrue(start.waitForExistence(timeout: 3))
        capture("songs")
        start.tap()
        chooseFixedLayout()
        XCTAssertTrue(app.staticTexts["1–20마디"].waitForExistence(timeout: 3))
        capture("start1")
        let paper = app.images["paper"]
        paper.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
        XCTAssertTrue(app.staticTexts["21–44마디"].exists)
        capture("start2")
        paper.swipeLeft()
        XCTAssertTrue(app.staticTexts["45–69마디"].exists)
        capture("start3")
        app.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertFalse(app.buttons["next"].isEnabled)
        capture("start4")
        paper.swipeRight()
        XCTAssertTrue(app.staticTexts["45–69마디"].exists)
        app.buttons["rewind"].tap()
        XCTAssertTrue(app.staticTexts["1–20마디"].exists)
    }
}
