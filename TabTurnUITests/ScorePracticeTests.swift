import UIKit
import XCTest

@MainActor
final class ScorePracticeTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        try await super.setUp()
        app.launchEnvironment["TABTURN_TEST_LIBRARY"] = UUID().uuidString
    }

    private func shot(_ name: String) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.lifetime = .keepAlways
        image.name = name
        add(image)
    }

    private func openBlankScore(_ language: String, source: URL? = nil, textSize: String? = nil) throws {
        continueAfterFailure = false
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = source ?? folder.appending(path: "Étude 100% · 春.pdf")
        if !FileManager.default.fileExists(atPath: url.path) { try writeScore(to: url) }
        launchScore(language, url: url, textSize: textSize)
    }

    private func writeScore(to url: URL) throws {
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 130)).writePDF(to: url) { context in
            for n in 1...4 {
                context.beginPage()
                let ink = context.cgContext
                ("\(n)" as NSString).draw(at: CGPoint(x: 18, y: 14),
                                          withAttributes: [.font: UIFont.systemFont(ofSize: 14)])
                for row in 0..<5 { ink.fill(CGRect(x: 18, y: 42 + row * 8, width: 364, height: 1)) }
                for x in stride(from: 108, to: 383, by: 91) {
                    ink.fill(CGRect(x: x, y: 42, width: 1, height: 33))
                    ink.fillEllipse(in: CGRect(x: x - 65, y: 54, width: 11, height: 8))
                    ink.fill(CGRect(x: x - 55, y: 31, width: 1, height: 27))
                }
            }
        }
    }

    private func launchScore(_ language: String, url: URL, textSize: String? = nil) {
        let region = ["ko": "ko_KR", "ja": "ja_JP", "en": "en_US", "es": "es_ES", "pt-BR": "pt_BR"][language]!
        app.launchArguments = ["-AppleLanguages", "(\(language))", "-AppleLocale", region,
                               "-editorGuideSeen", "YES", "-scanNoticeSeen", "YES", "-importRowLimit", "1",
                               // Whatever a test that stopped halfway left behind, the buttons start from their defaults.
                               "-volumeTurnsEnabled", "NO", "-remoteBindings", "{}",
                               "-youTubePrivacyV1", "NO"] + (textSize.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? [])
        app.launchEnvironment["TABTURN_TEST_OPEN_PDF"] = url.path
        app.launch()
        XCTAssertTrue(app.buttons["backing"].waitForExistence(timeout: 14))
        XCTAssertFalse(app.buttons["editorCancel"].exists)
        XCTAssertFalse(app.buttons["guideDone"].exists)
    }

    private func startUnaccompanied(_ language: String, source: URL? = nil) throws {
        try openBlankScore(language, source: source)
        if source != nil { enableTurnSync() }
        XCTAssertFalse(app.webViews.firstMatch.exists)
        shot("plain-\(language)")
        app.buttons["backing"].tap()
        let clock = app.buttons["useScore"]
        XCTAssertTrue(clock.waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["videoSearch"].exists)
        let callToAction = ["ko": "악보만으로 기록", "en": "Mark turns without audio", "ja": "楽譜だけで記録",
                            "es": "Marcar sin audio", "pt-BR": "Marcar sem áudio"][language]!
        XCTAssertTrue(clock.label.contains(callToAction), clock.label)
        shot("setup-\(language)")
        clock.tap()
        let play = app.buttons["playBacking"]
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        XCTAssertFalse(app.webViews.firstMatch.exists)
        XCTAssertFalse(app.buttons["recordTurns"].isEnabled)
        play.tap()
        let time = app.staticTexts["mediaTime"]
        let moving = expectation(for: NSPredicate(format: "label BEGINSWITH '0:0' AND NOT (label BEGINSWITH '0:00')"),
                                 evaluatedWith: time)
        wait(for: [moving], timeout: 6)
        let mark = app.buttons["recordTurns"]
        XCTAssertTrue(mark.isHittable)
        mark.tap()
        XCTAssertTrue(app.buttons["finishRecording"].waitForExistence(timeout: 3))
        shot("marked-\(language)")
    }

    func testCancelGivesBackTheLoopTheEditorWasOpenedWith() throws {
        try openBlankScore("ko")
        app.buttons["backing"].tap()
        XCTAssertTrue(app.buttons["useScore"].waitForExistence(timeout: 5))
        app.buttons["useScore"].tap()
        let options = app.buttons["backingOptions"], mark = app.buttons["markBackingLoop"], clear = app.buttons["clearBackingLoop"]
        func openLoop() {
            XCTAssertTrue(options.waitForExistence(timeout: 5))
            options.tap()
            let loop = app.buttons.matching(NSPredicate(format: "label CONTAINS '구간 반복'")).firstMatch, form = app.collectionViews.firstMatch
            XCTAssertTrue(form.waitForExistence(timeout: 4))
            for _ in 0..<4 where !loop.exists || !loop.isHittable { form.swipeUp() }
            loop.tap()
            for _ in 0..<3 where !mark.exists || !mark.isHittable { form.swipeUp() }
        }
        openLoop()
        XCTAssertTrue(mark.label.contains("A"), mark.label)
        mark.tap()
        XCTAssertTrue(clear.waitForExistence(timeout: 3))
        app.buttons["취소"].tap()
        openLoop()
        XCTAssertFalse(clear.exists, "Nothing was kept")
        XCTAssertTrue(mark.label.contains("A"), mark.label)
        // What was saved stays, also after a later cancel.
        mark.tap()
        app.buttons["saveTiming"].tap()
        openLoop()
        clear.tap()
        app.buttons["취소"].tap()
        openLoop()
        XCTAssertTrue(clear.exists)
    }

    /// Marks one turn after another until the last page, without waiting for the music.
    private func markToTheEnd(_ check: () -> Void = {}) {
        let record = app.buttons["recordTurns"]
        for _ in 0..<12 where record.label != "마지막 쪽" {
            app.buttons["forwardTen"].tap()
            XCTAssertTrue(record.wait(for: \.isEnabled, toEqual: true, timeout: 4))
            record.tap()
            XCTAssertTrue(app.buttons["finishRecording"].waitForExistence(timeout: 4))
            check()
        }
        XCTAssertEqual(record.label, "마지막 쪽")
    }

    func testPlayAndMarkKeepTheirPlacesFromTheFirstTapToReplay() throws {
        XCUIDevice.shared.orientation = .portrait
        try openBlankScore("ko")
        app.buttons["backing"].tap()
        XCTAssertTrue(app.buttons["useScore"].waitForExistence(timeout: 5))
        app.buttons["useScore"].tap()
        let play = app.buttons["playBacking"], record = app.buttons["recordTurns"], options = app.buttons["backingOptions"]
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        XCTAssertFalse(record.isEnabled)
        let place = record.frame, left = play.frame
        XCTAssertGreaterThanOrEqual(place.height, 48)
        XCTAssertGreaterThanOrEqual(place.width, app.frame.width / 2)
        XCTAssertGreaterThanOrEqual(options.frame.minX - place.maxX, 12)
        markToTheEnd {
            XCTAssertEqual(record.frame.minX, place.minX, accuracy: 0.5)
            XCTAssertEqual(record.frame.width, place.width, accuracy: 0.5)
            XCTAssertEqual(record.frame.minY, place.minY, accuracy: 0.5)
        }
        XCTAssertFalse(record.isEnabled)
        // The lines stay on the pages they were marked on.
        let sheet = app.images["paper"], page = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH '쪽' AND label CONTAINS ' / '")).firstMatch
        let paper = sheet.frame, shown = page.label
        app.buttons["finishRecording"].tap()
        XCTAssertTrue(app.buttons["practiceMedia"].waitForExistence(timeout: 5))
        XCTAssertEqual(sheet.frame.height, paper.height, accuracy: 0.5)
        XCTAssertEqual(page.label, shown)
        XCTAssertEqual(play.frame.midX, left.midX, accuracy: 2)
        XCTAssertEqual(play.frame.midY, left.midY, accuracy: 2)
    }

    /// One mark of four pages: the second page never turns by itself, so it must not count down.
    func testAfterMarkingTheBarWaitsWhereNoTurnIsSavedAndOutlivesFullScreen() throws {
        XCUIDevice.shared.orientation = .portrait
        try openBlankScore("ko")
        app.buttons["backing"].tap()
        XCTAssertTrue(app.buttons["useScore"].waitForExistence(timeout: 5))
        app.buttons["useScore"].tap()
        let record = app.buttons["recordTurns"], forward = app.buttons["forwardTen"], play = app.buttons["playBacking"]
        XCTAssertTrue(forward.waitForExistence(timeout: 5))
        forward.tap()
        XCTAssertTrue(record.wait(for: \.isEnabled, toEqual: true, timeout: 4))
        record.tap()
        let readout = app.descendants(matching: .any)["screenTiming"].firstMatch
        XCTAssertTrue(readout.waitForExistence(timeout: 4))
        XCTAssertTrue(readout.label.contains("남음"), "The forecast stays while marking: \(readout.label)")
        app.buttons["finishRecording"].tap()
        XCTAssertTrue(app.buttons["practiceMedia"].waitForExistence(timeout: 5))
        app.buttons["rewind"].tap()
        XCTAssertTrue(app.staticTexts["원본 1쪽"].waitForExistence(timeout: 4))
        XCTAssertTrue(readout.label.contains("남음"), "This turn is saved: \(readout.label)")
        play.tap()
        forward.tap()
        XCTAssertTrue(app.staticTexts["원본 2쪽"].waitForExistence(timeout: 4))
        play.tap()
        XCTAssertTrue(readout.label.contains("기록 대기"), readout.label)
        XCTAssertFalse(readout.label.contains("남음"), readout.label)

        let paper = app.images["paper"], height = paper.frame.height
        app.buttons["fullScreen"].tap()
        XCTAssertTrue(forward.waitForNonExistence(timeout: 4))
        paper.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["exitFull"].waitForExistence(timeout: 4))
        app.buttons["exitFull"].tap()
        XCTAssertTrue(forward.waitForExistence(timeout: 4), "The bar for marking comes back")
        XCTAssertEqual(paper.frame.height, height, accuracy: 0.5)
    }

    /// The recording is silent and is not played. Only the choice of a bar is looked at.
    func testAChosenBarAndItsOpenWheelSurviveTurningTheDevice() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let tab = folder.appending(path: "song.gp"), audio = folder.appending(path: "Practice.wav")
        try TestTabs.song.write(to: tab)
        try TestTabs.silence(seconds: 60).write(to: audio)
        app.launchArguments = ["-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR", "-importRowLimit", "0"]
        app.launchEnvironment["TABTURN_TEST_OPEN_PDF"] = tab.path
        app.launchEnvironment["TABTURN_TEST_AUDIO"] = audio.path
        app.launch()
        XCTAssertTrue(app.buttons["practiceMedia"].waitForExistence(timeout: 14))
        app.buttons["practiceMedia"].tap()
        let track = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'backing.'")).firstMatch
        XCTAssertTrue(track.waitForExistence(timeout: 5))
        track.tap()
        let match = app.buttons["matchBar"], wheel = app.pickerWheels.firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: 5))
        app.buttons["chooseBar"].tap()
        XCTAssertTrue(wheel.waitForExistence(timeout: 4))
        wheel.adjust(toPickerWheelValue: "10마디")
        wait(for: [expectation(for: NSPredicate(format: "value == '10마디'"), evaluatedWith: wheel)], timeout: 6)
        turn(.landscapeLeft)
        XCTAssertTrue(wheel.waitForExistence(timeout: 5), "The wheel stays open")
        XCTAssertEqual(wheel.value as? String, "10마디")
        turn(.portrait)
        XCTAssertTrue(wheel.waitForExistence(timeout: 5))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        XCTAssertTrue(wheel.waitForNonExistence(timeout: 4))
        XCTAssertEqual(match.label, "10마디 시작")
        turn(.landscapeLeft)
        XCTAssertTrue(match.waitForExistence(timeout: 5))
        XCTAssertEqual(match.label, "10마디 시작", "Another bar would be marked instead")
    }

    private func turn(_ orientation: UIDeviceOrientation) {
        XCUIDevice.shared.orientation = orientation
        let app = self.app
        let turned = expectation(for: NSPredicate { _, _ in
            MainActor.assumeIsolated { (app.frame.width > app.frame.height) == orientation.isLandscape }
        }, evaluatedWith: app)
        wait(for: [turned], timeout: 15)
    }

    func testSpeedMenuCanBeCancelledAndKeepsTheChosenSpeed() throws {
        try openBlankScore("ko")
        app.buttons["backing"].tap()
        XCTAssertTrue(app.buttons["useScore"].waitForExistence(timeout: 5))
        app.buttons["useScore"].tap()
        let rate = app.buttons["mediaRate"], cancel = app.buttons["취소"].firstMatch, slower = app.buttons["0.75배"].firstMatch
        XCTAssertTrue(rate.waitForExistence(timeout: 5))
        XCTAssertEqual(rate.value as? String, "1배")
        rate.tap()
        XCTAssertTrue(cancel.waitForExistence(timeout: 4))
        XCTAssertTrue(slower.exists)
        cancel.tap()
        XCTAssertTrue(slower.waitForNonExistence(timeout: 4))
        XCTAssertEqual(rate.value as? String, "1배")
        rate.tap()
        XCTAssertTrue(slower.waitForExistence(timeout: 4))
        slower.tap()
        XCTAssertTrue(slower.waitForNonExistence(timeout: 4))
        XCTAssertEqual(rate.value as? String, "0.75배")
    }

    /// Lists create their rows only after scrolling.
    private func reveal(_ element: XCUIElement) {
        for _ in 0..<12 where !element.exists || !element.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.isHittable, "\(element)")
    }

    /// The system may list one button of an alert twice.
    private func answer(_ label: String) {
        let button = app.alerts.buttons[label].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 4), label)
        button.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 4))
    }

    func testRemoteResetIsTheLastRowAndAsksFirst() throws {
        try openBlankScore("ko")
        app.buttons["settings"].tap()
        XCTAssertTrue(app.buttons["done"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars.buttons["reset"].exists)
        let volume = app.switches["volumeEnabled"].firstMatch, reset = app.buttons["reset"]
        reveal(volume)
        volume.switches.firstMatch.tap()
        reveal(reset)
        XCTAssertTrue(reset.wait(for: \.isEnabled, toEqual: true, timeout: 4))
        reset.tap()
        answer("취소")
        XCTAssertTrue(reset.isEnabled)
        XCTAssertEqual(volume.value as? String, "1")
        reset.tap()
        answer("초기화")
        XCTAssertTrue(reset.wait(for: \.isEnabled, toEqual: false, timeout: 4))
        XCTAssertEqual(volume.value as? String, "0")
    }

    func testLeavingTheEditorAndMergingCanBothBeCancelled() throws {
        try openBlankScore("ko")
        let cancel = app.buttons["editorCancel"], count = app.staticTexts["editorCount"], alert = app.alerts.firstMatch
        func openEditor() {
            app.buttons["songs"].tap()
            app.buttons["editScore"].tap()
            XCTAssertTrue(cancel.waitForExistence(timeout: 6))
        }
        openEditor()
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5), "Nothing had changed")
        openEditor()
        app.buttons["duplicateSlice"].tap()
        let edited = count.label
        app.buttons["joinSlice"].tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 4))
        for neighbor in ["1번", "3번"] {
            XCTAssertTrue(alert.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", neighbor)).firstMatch.exists, neighbor)
        }
        answer("취소")
        XCTAssertEqual(count.label, edited)
        cancel.tap()
        XCTAssertTrue(alert.buttons["버리고 닫기"].firstMatch.waitForExistence(timeout: 4))
        answer("계속 편집")
        XCTAssertEqual(count.label, edited)
        cancel.tap()
        answer("버리고 닫기")
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
        openEditor()
        XCTAssertNotEqual(count.label, edited)
    }

    func testClearingMarksNamesTheScoreAndCountAndWaitsForSave() throws {
        try openBlankScore("ko")
        app.buttons["backing"].tap()
        XCTAssertTrue(app.buttons["useScore"].waitForExistence(timeout: 5))
        app.buttons["useScore"].tap()
        for page in 2...3 {
            XCTAssertTrue(app.buttons["forwardTen"].waitForExistence(timeout: 5))
            app.buttons["forwardTen"].tap()
            app.buttons["recordTurns"].tap()
            let turned = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "\(page) / ")).firstMatch
            XCTAssertTrue(turned.waitForExistence(timeout: 5))
        }
        app.buttons["finishRecording"].tap()
        let options = app.buttons["backingOptions"], clear = app.buttons["resetTiming"], alert = app.alerts.firstMatch
        func ask() {
            XCTAssertTrue(options.waitForExistence(timeout: 5))
            options.tap()
            XCTAssertTrue(app.buttons["saveTiming"].waitForExistence(timeout: 5))
            reveal(clear)
            clear.tap()
            let question = NSPredicate(format: "label CONTAINS '100% · ' AND label CONTAINS '기록 2개'")
            XCTAssertTrue(alert.staticTexts.matching(question).firstMatch.waitForExistence(timeout: 4), app.debugDescription)
        }
        ask()
        answer("취소")
        XCTAssertTrue(clear.exists)
        clear.tap()
        answer("지우기")
        XCTAssertTrue(clear.waitForNonExistence(timeout: 4))
        app.navigationBars.buttons["취소"].tap()
        // Nothing was saved, so both marks are still counted.
        ask()
    }

    func testWithdrawingYouTubeConsentAsksAndSaysThatItIsDone() throws {
        try openBlankScore("ko")
        // A launch argument would win over the choice made in the app.
        app.terminate()
        let consent = try XCTUnwrap(app.launchArguments.firstIndex(of: "-youTubePrivacyV1"))
        app.launchArguments.removeSubrange(consent...consent + 1)
        app.launchEnvironment["TABTURN_TEST_OPEN_PDF"] = nil
        app.launch()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'open.'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 14))
        row.tap()
        XCTAssertTrue(app.buttons["backing"].waitForExistence(timeout: 14))
        app.buttons["backing"].tap()
        XCTAssertTrue(app.buttons["videoSearch"].waitForExistence(timeout: 5))
        app.buttons["videoSearch"].tap()
        XCTAssertTrue(app.buttons["allowYouTube"].waitForExistence(timeout: 5))
        app.buttons["allowYouTube"].tap()
        XCTAssertTrue(app.buttons["closeVideoSearch"].waitForExistence(timeout: 5))
        app.buttons["closeVideoSearch"].tap()
        app.buttons["닫기"].tap()
        XCTAssertTrue(app.buttons["settings"].waitForExistence(timeout: 5))
        app.buttons["settings"].tap()
        XCTAssertTrue(app.buttons["done"].waitForExistence(timeout: 5))
        reveal(app.buttons["rightsNotice"])
        app.buttons["rightsNotice"].tap()
        XCTAssertTrue(app.navigationBars["저작권 및 개인정보"].waitForExistence(timeout: 5))
        let withdraw = app.buttons["revokeYouTube"]
        reveal(withdraw)
        withdraw.tap()
        answer("취소")
        XCTAssertTrue(withdraw.exists)
        withdraw.tap()
        answer("동의 철회")
        XCTAssertTrue(app.staticTexts["youTubeWithdrawn"].waitForExistence(timeout: 4))
        XCTAssertFalse(withdraw.exists)
        XCTAssertFalse(app.webViews.firstMatch.exists)
    }

    func testEachMarkingUnitGrowsWithTheText() throws {
        try openBlankScore("ko", textSize: "UICTContentSizeCategoryAccessibilityXXXL")
        app.buttons["backing"].tap()
        let screen = app.buttons["화면마다"], line = app.buttons["줄마다"]
        XCTAssertTrue(screen.waitForExistence(timeout: 5))
        shot("units-large")
        for unit in [screen, line] { XCTAssertGreaterThan(unit.frame.height, 60, unit.label) }
        XCTAssertTrue(screen.isSelected)
        line.tap()
        XCTAssertTrue(line.isSelected)
        XCTAssertFalse(screen.isSelected)
        shot("units-line")
    }

    func testFullScreenShowsOnlyTheTimeToAnActualTurn() throws {
        try openBlankScore("ko")
        app.buttons["backing"].tap()
        XCTAssertTrue(app.buttons["useScore"].waitForExistence(timeout: 5))
        app.buttons["useScore"].tap()
        let play = app.buttons["playBacking"]
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        play.tap()
        let ready = expectation(for: NSPredicate(format: "label MATCHES '0:0[6-9].*'"),
                                evaluatedWith: app.staticTexts["mediaTime"])
        wait(for: [ready], timeout: 11)
        app.buttons["recordTurns"].tap()
        XCTAssertTrue(app.staticTexts["원본 2쪽"].waitForExistence(timeout: 4))
        play.tap()
        app.buttons["rewind"].tap()
        XCTAssertTrue(app.buttons["practiceMedia"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["backing"].exists, "Only one shortcut should open the same practice sheet.")
        app.buttons["fullScreen"].tap()
        let paper = app.images["paper"]
        let bar = app.descendants(matching: .any)["fullTurnProgress"].firstMatch
        XCTAssertTrue(app.buttons["next"].waitForNonExistence(timeout: 4))
        XCTAssertFalse(bar.exists)
        let center = paper.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.tap()
        let fullPlay = app.buttons["fullPlay"]
        XCTAssertTrue(fullPlay.waitForExistence(timeout: 4))
        fullPlay.tap()
        XCTAssertTrue(bar.waitForExistence(timeout: 3))
        XCTAssertLessThanOrEqual(bar.frame.height, 8)
        XCTAssertGreaterThan(bar.frame.width, paper.frame.width * 0.9)
        let firstValue = try XCTUnwrap(bar.value as? String)
        let changed = expectation(for: NSPredicate(format: "value != %@", firstValue), evaluatedWith: bar)
        wait(for: [changed], timeout: 3)
        shot("turn-underway")
        XCTAssertFalse(app.buttons["next"].exists)
        let newPage = expectation(for: NSPredicate(format: "label CONTAINS '원본 2쪽'"), evaluatedWith: paper)
        wait(for: [newPage], timeout: 9)
        XCTAssertTrue(bar.waitForNonExistence(timeout: 3))
        shot("no-invented-turn")
        center.tap()
        XCTAssertTrue(app.buttons["exitFull"].waitForExistence(timeout: 3))
    }

    private func openSyncAndToggle() {
        let settings = app.buttons["settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        let link = app.buttons["syncSettings"]
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        if !link.isHittable { app.swipeUp() }
        link.tap()
        let toggle = app.switches["syncEnabled"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "0")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
    }

    private func enableTurnSync() {
        openSyncAndToggle()
        XCTAssertTrue(app.descendants(matching: .any)["syncChecked"].firstMatch.waitForExistence(timeout: 7))
        shot("sync-enabled")
        closeSyncSettings()
    }

    private func closeSyncSettings() {
        let side = app.buttons["BackButton"]
        (side.exists ? side : app.navigationBars.buttons.element(boundBy: 0)).tap()
        XCTAssertTrue(app.buttons["done"].waitForExistence(timeout: 5))
        app.buttons["done"].tap()
    }

    func testIndependentLibrariesOptInAndReplayWithoutTheReference() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "Étude \(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        app.launchEnvironment["TABTURN_TEST_SYNC"] = UUID().uuidString
        try startUnaccompanied("ko", source: file)
        app.buttons["playBacking"].tap()
        app.buttons["finishRecording"].tap()
        XCTAssertTrue(app.buttons["practiceMedia"].waitForExistence(timeout: 5))
        app.terminate()

        app.launchEnvironment["TABTURN_TEST_LIBRARY"] = UUID().uuidString
        try openBlankScore("ko", source: file)
        XCTAssertFalse(app.buttons["playBacking"].exists)
        enableTurnSync()
        let play = app.buttons["playBacking"]
        XCTAssertTrue(play.waitForExistence(timeout: 6))
        XCTAssertFalse(app.webViews.firstMatch.exists)
        XCTAssertEqual(app.staticTexts["mediaTime"].label, "0:00.0")
        XCTAssertTrue(app.staticTexts["원본 1쪽"].exists)
        play.tap()
        XCTAssertTrue(app.staticTexts["원본 2쪽"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.webViews.firstMatch.exists)
        shot("second-library")
        play.tap()
        let next = app.buttons["next"]
        for _ in 0..<2 {
            XCTAssertTrue(next.isEnabled)
            next.tap()
        }
        XCTAssertTrue(app.staticTexts["finalScreen"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["scoreCountdown"].exists)
        XCTAssertFalse(next.isEnabled)
        shot("final-screen-label")
    }

    func testAmbiguousPDFCanBePairedFromTheLibraryWithoutLosingACopy() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "Étude.pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        app.launchEnvironment["TABTURN_TEST_SYNC"] = UUID().uuidString
        try openBlankScore("ko", source: file)
        app.terminate()
        try openBlankScore("ko", source: file)
        openSyncAndToggle()
        let choices = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'primary.'"))
        XCTAssertTrue(choices.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(choices.count, 2)
        XCTAssertNotEqual(choices.element(boundBy: 0).label, choices.element(boundBy: 1).label)
        let current = choices.matching(NSPredicate(format: "label CONTAINS '현재 악보'"))
        XCTAssertEqual(current.count, 1)
        closeSyncSettings()
        app.buttons["libraryBack"].tap()
        let review = app.buttons["reviewSync"].firstMatch
        XCTAssertTrue(review.waitForExistence(timeout: 6))
        shot("library-review")
        review.tap()
        XCTAssertTrue(choices.firstMatch.waitForExistence(timeout: 4))
        if !choices.firstMatch.isHittable { app.swipeUp() }
        shot("choose-primary")
        choices.firstMatch.tap()
        XCTAssertTrue(choices.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["syncChecked"].firstMatch.waitForExistence(timeout: 6))
        let side = app.buttons["BackButton"]
        (side.exists ? side : app.navigationBars.buttons.element(boundBy: 0)).tap()
        let scores = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'open.'"))
        XCTAssertTrue(scores.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(scores.count, 2)
        XCTAssertFalse(review.exists)
    }

    func testSyncSettingsAreAvailableFromTheLibrary() throws {
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR"]
        app.launch()
        XCTAssertTrue(app.buttons["settings"].waitForExistence(timeout: 8))
        app.buttons["settings"].tap()
        let sync = app.buttons["syncSettings"]
        XCTAssertTrue(sync.waitForExistence(timeout: 4))
        sync.tap()
        XCTAssertTrue(app.switches["syncEnabled"].waitForExistence(timeout: 4))
        shot("sync-preferences")
    }

    func testRecordWithoutMediaThenReplayAfterRelaunch() throws {
        try startUnaccompanied("ko")
        let score = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'score.'")).firstMatch
        XCTAssertTrue(score.exists)
        let id = score.identifier.replacingOccurrences(of: "score.", with: "")
        XCTAssertEqual(score.label, "원본 2쪽")
        app.terminate()
        app.launchEnvironment["TABTURN_TEST_OPEN_PDF"] = nil
        app.launch()
        let original = app.buttons["open." + id]
        XCTAssertTrue(original.waitForExistence(timeout: 12))
        XCTAssertTrue(original.label.contains("넘김 기록"), original.label)
        XCTAssertTrue(original.label.contains("Étude 100% · 春"), original.label)
        shot("library-ko")
        original.tap()
        let play = app.buttons["playBacking"]
        XCTAssertTrue(play.waitForExistence(timeout: 6))
        XCTAssertFalse(app.webViews.firstMatch.exists)
        XCTAssertFalse(app.buttons["recordTurns"].exists)
        XCTAssertEqual(score.label, "원본 1쪽")
        XCTAssertEqual(app.staticTexts["mediaTime"].label, "0:00.0")
        shot("return-ko")
        play.tap()
        XCTAssertTrue(app.staticTexts["원본 2쪽"].waitForExistence(timeout: 7))
        XCTAssertFalse(app.webViews.firstMatch.exists)
        XCTAssertTrue(app.staticTexts["unmarkedNextTurn"].waitForExistence(timeout: 3))
        shot("replay-ko")
        app.buttons["practiceMedia"].tap()
        app.buttons["resumeMarking"].tap()
        XCTAssertTrue(app.buttons["recordTurns"].waitForExistence(timeout: 4))
    }

    func testEnglishCopyOpensAtThreeQuarterSpeedWithoutChangingTheOriginal() throws {
        try startUnaccompanied("en")
        let title = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'score.'")).firstMatch
        let originalID = title.identifier.replacingOccurrences(of: "score.", with: "")
        XCTAssertEqual(title.label, "PDF page 2")
        app.buttons["finishRecording"].tap()
        let practice = app.buttons["practiceMedia"]
        XCTAssertTrue(practice.waitForExistence(timeout: 4))
        practice.tap()
        let copy = app.buttons["practiceCopy"]
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        shot("saved-en")
        copy.tap()
        let make = app.buttons["makePracticeCopy"]
        XCTAssertTrue(make.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["copySpeed"].label, "0.75×")
        shot("copy-en")
        make.tap()
        XCTAssertTrue(make.waitForNonExistence(timeout: 6))
        XCTAssertTrue(practice.waitForExistence(timeout: 6))
        XCTAssertNotEqual(title.identifier, "score." + originalID)
        XCTAssertEqual(title.label, "PDF page 1")
        XCTAssertEqual(app.buttons["mediaRate"].value as? String, "0.75×")
        XCTAssertFalse(app.webViews.firstMatch.exists)
        shot("slower-en")
        app.buttons["libraryBack"].tap()
        let original = app.buttons["open." + originalID]
        XCTAssertTrue(original.waitForExistence(timeout: 6))
        XCTAssertTrue(original.label.contains("Turns saved"))
        shot("library-en")
        original.tap()
        XCTAssertTrue(practice.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["mediaRate"].value as? String, "1×")
        XCTAssertFalse(app.webViews.firstMatch.exists)
    }

    func testJapaneseTimingAndPractice() throws {
        try checkLocalizedPractice("ja", page: "原本 2ページ", heading: "譜めくりと練習")
    }

    func testSpanishTimingAndPractice() throws {
        try checkLocalizedPractice("es", page: "PDF pág. 2", heading: "Pasar página y practicar")
    }

    func testPortugueseTimingAndPractice() throws {
        try checkLocalizedPractice("pt-BR", page: "PDF pág. 2", heading: "Viradas e prática")
    }

    /// A Guitar Pro file needs no marks: it opens ready to play, slow or in a loop of whole bars.
    func testATabPlaysByTheBeatsOfItsFile() throws {
        continueAfterFailure = false
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).gp")
        try TestTabs.song.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        app.launchArguments = ["-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR", "-importRowLimit", "1"]
        app.launchEnvironment["TABTURN_TEST_OPEN_PDF"] = url.path
        app.launch()
        let play = app.buttons["playBacking"], loop = app.buttons["loopBars"], paper = app.descendants(matching: .any)["paper"]
        XCTAssertTrue(play.waitForExistence(timeout: 14))
        XCTAssertFalse(app.buttons["backing"].exists)
        XCTAssertFalse(app.buttons["backingOptions"].exists)
        XCTAssertEqual(paper.value as? String, "현재 1마디")
        shot("tab-open")

        // The ends of the loop are set at rest. Then every bar in it comes round again until it is seen.
        loop.tap()
        XCTAssertEqual(loop.label, "이 마디까지 반복")
        app.buttons["next"].tap()
        let end = try XCTUnwrap((paper.value as? String)?.filter(\.isNumber))
        XCTAssertNotEqual(end, "1")
        loop.tap()
        XCTAssertEqual(loop.label, "반복 해제")
        XCTAssertEqual(loop.value as? String, "1–\(end)")
        XCTAssertEqual(paper.value as? String, "현재 1마디")
        app.buttons["mediaRate"].tap()
        app.buttons["2배"].tap()
        play.tap()
        for bar in ["2", end, "1"] {
            wait(for: [expectation(for: NSPredicate(format: "value == '현재 \(bar)마디'"), evaluatedWith: paper)], timeout: 40)
        }
        shot("tab-playing")
        play.tap()
        loop.tap()
        XCTAssertEqual(loop.label, "이 마디부터 반복")

        app.buttons["layout"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["tabWords"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.descendants(matching: .any)["tabPart"].exists, "One part to play leaves nothing to choose")
        shot("tab-layout")
        let words = app.descendants(matching: .any)["tabWords"].firstMatch
        words.tap()
        app.buttons["없음"].firstMatch.tap()
        app.buttons["cancelLayout"].tap()
        app.buttons["layout"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS '노래'")).firstMatch.waitForExistence(timeout: 4), "Cancel gives the words back")
    }

    func testATabGoesOnAfterTheAppHasEndedAndBesideAnotherWithTheSameLines() throws {
        continueAfterFailure = false
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let tab = folder.appending(path: "song.gp"), audio = folder.appending(path: "Practice.wav")
        try TestTabs.song.write(to: tab)
        try TestTabs.silence(seconds: 60).write(to: audio)
        app.launchArguments = ["-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR", "-importRowLimit", "0"]
        let match = app.buttons["matchBar"], paper = app.descendants(matching: .any)["paper"]
        func launchWithRecording() {
            app.launchEnvironment["TABTURN_TEST_OPEN_PDF"] = tab.path
            app.launchEnvironment["TABTURN_TEST_AUDIO"] = audio.path
            app.launch()
            XCTAssertTrue(app.buttons["practiceMedia"].waitForExistence(timeout: 14))
            app.buttons["practiceMedia"].tap()
            let track = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'backing.'")).firstMatch
            XCTAssertTrue(track.waitForExistence(timeout: 5))
            track.tap()
            XCTAssertTrue(match.waitForExistence(timeout: 5))
        }
        launchWithRecording()
        match.tap()
        XCTAssertEqual(paper.value as? String, "현재 1마디")
        app.buttons["next"].tap()
        wait(for: [expectation(for: NSPredicate(format: "value BEGINSWITH '현재' AND value != '현재 1마디'"), evaluatedWith: paper)], timeout: 5)
        let left = try XCTUnwrap(paper.value as? String)
        // The home button of an open Duo is not always heard. Another app in front sends this one away on every device.
        XCUIApplication(bundleIdentifier: "com.apple.Preferences").activate()
        wait(for: [expectation(for: NSPredicate(format: "state != %d", XCUIApplication.State.runningForeground.rawValue), evaluatedWith: app)], timeout: 20)
        app.terminate()

        app.launchEnvironment["TABTURN_TEST_OPEN_PDF"] = nil
        app.launchEnvironment["TABTURN_TEST_AUDIO"] = nil
        app.launch()
        let score = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'open.'")).firstMatch
        XCTAssertTrue(score.waitForExistence(timeout: 14))
        score.tap()
        XCTAssertTrue(match.waitForExistence(timeout: 8), "The recording is chosen again")
        XCTAssertEqual(paper.value as? String, left)
        shot("goes-on")
        app.terminate()

        // A second copy has the same lines. What was chosen on its wheel is not meant for the first.
        launchWithRecording()
        app.buttons["chooseBar"].tap()
        let wheel = app.pickerWheels.firstMatch
        XCTAssertTrue(wheel.waitForExistence(timeout: 4))
        wheel.adjust(toPickerWheelValue: "10마디")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        XCTAssertTrue(wheel.waitForNonExistence(timeout: 4))
        XCTAssertEqual(match.label, "10마디 시작")
        for copy in 0..<2 where match.label == "10마디 시작" {
            app.buttons["songs"].tap()
            let entry = app.buttons.matching(NSPredicate(format: "label == '강을 따라'")).element(boundBy: copy)
            XCTAssertTrue(entry.waitForExistence(timeout: 4))
            entry.tap()
            _ = entry.waitForNonExistence(timeout: 4)
            _ = match.waitForExistence(timeout: 4)
        }
        XCTAssertEqual(paper.value as? String, left)
        XCTAssertNotEqual(match.label, "10마디 시작")
        shot("other-tab")
    }

    func testOneTapMatchesARecordingToATab() throws {
        continueAfterFailure = false
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let tab = folder.appending(path: "song.gp"), audio = folder.appending(path: "Practice.wav")
        try TestTabs.song.write(to: tab)
        try TestTabs.silence(seconds: 60).write(to: audio)
        app.launchArguments = ["-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR", "-importRowLimit", "0"]
        app.launchEnvironment["TABTURN_TEST_OPEN_PDF"] = tab.path
        app.launchEnvironment["TABTURN_TEST_AUDIO"] = audio.path
        app.launch()
        let play = app.buttons["playBacking"], match = app.buttons["matchBar"], paper = app.descendants(matching: .any)["paper"]
        XCTAssertTrue(app.buttons["practiceMedia"].waitForExistence(timeout: 14))
        app.buttons["practiceMedia"].tap()
        let track = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'backing.'")).firstMatch
        XCTAssertTrue(track.waitForExistence(timeout: 5))
        shot("match-picker")
        track.tap()
        XCTAssertTrue(match.waitForExistence(timeout: 5))
        XCTAssertEqual(match.label, "1마디 시작")
        XCTAssertNil((paper.value as? String).flatMap { $0.isEmpty ? nil : $0 }, "No bar is shown before the first tap")
        play.tap()
        wait(for: [expectation(for: NSPredicate(format: "NOT label BEGINSWITH '0:00'"), evaluatedWith: app.staticTexts["mediaTime"])], timeout: 8)
        shot("match-waiting")
        match.tap()
        wait(for: [expectation(for: NSPredicate(format: "label != '1마디 시작'"), evaluatedWith: match)], timeout: 25)
        shot("match-playing")
        play.tap()
        app.buttons["chooseBar"].tap()
        let wheel = app.pickerWheels.firstMatch
        XCTAssertTrue(wheel.waitForExistence(timeout: 4))
        wheel.adjust(toPickerWheelValue: "10마디")
        wait(for: [expectation(for: NSPredicate(format: "value == '10마디'"), evaluatedWith: wheel)], timeout: 6)
        shot("match-choosing")
        XCTAssertEqual(app.buttons["matchChosen"].label, "10마디 시작")
        app.buttons["matchChosen"].tap()
        XCTAssertTrue(wheel.waitForNonExistence(timeout: 4))
        XCTAssertEqual(paper.value as? String, "현재 10마디")
        app.buttons["chooseBar"].tap()
        XCTAssertTrue(app.buttons["clearBars"].waitForExistence(timeout: 4))
        app.buttons["clearBars"].tap()
        XCTAssertEqual(match.label, "1마디 시작")
        app.buttons["backing"].tap()
        XCTAssertTrue(app.buttons["useScore"].waitForExistence(timeout: 5))
        app.buttons["useScore"].tap()
        XCTAssertTrue(app.buttons["practiceMedia"].waitForExistence(timeout: 5), "The tab goes on alone")
        XCTAssertFalse(match.exists)
    }

    /// Scrolls until the element can be tapped, to one end of the screen and then to the other: when a notice
    /// above goes away, the rows move up and may be out of sight there. Half a screen at a time passes no row unseen.
    private func reach(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        func inReach() -> Bool { element.exists && element.isHittable }
        for up in [true, false] {
            var last = Data()
            for _ in 0..<30 where !inReach() {
                let bar = app.navigationBars.firstMatch, keyboard = app.keyboards.firstMatch
                let top = bar.exists ? bar.frame.maxY : 0, height = (keyboard.exists ? keyboard.frame.minY : app.frame.maxY) - top
                let start = app.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: app.frame.midX, dy: top + height * (up ? 0.75 : 0.25)))
                start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: height * (up ? -0.5 : 0.5))),
                            withVelocity: .slow, thenHoldForDuration: 0.1)
                let now = XCUIScreen.main.screenshot().pngRepresentation
                if now == last { break } // The end. Nothing moves any more.
                last = now
            }
        }
        XCTAssertTrue(inReach(), "\(element) can't be reached", file: file, line: line)
    }

    /// Replaces what the field holds, wherever a tap has put the cursor.
    private func retype(_ field: XCUIElement, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        // An empty field gives its hint as its value.
        func left() -> String {
            let value = field.value as? String ?? ""
            return value == field.placeholderValue ? "" : value
        }
        for attempt in 0..<4 where !left().isEmpty {
            if attempt > 0 { field.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap() }
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: left().count))
        }
        XCTAssertEqual(left(), "", "The old text is still there", file: file, line: line)
        field.typeText(text)
    }

    /// The field being typed in lies between the title bar and the keyboard.
    private func expectInView(_ field: XCUIElement) {
        let bar = app.navigationBars["넘김과 연습"], keyboard = app.keyboards.firstMatch
        let seen = expectation(for: NSPredicate { _, _ in
            MainActor.assumeIsolated {
                keyboard.exists && field.exists && field.frame.height > 0 &&
                    field.frame.minY >= bar.frame.maxY - 0.5 && field.frame.maxY <= keyboard.frame.minY + 0.5
            }
        }, evaluatedWith: app)
        wait(for: [seen], timeout: 6)
    }

    /// Drags the form up by hand to an element. No drag may end with the form back at the field.
    private func dragUp(to element: XCUIElement, past field: XCUIElement) {
        let bar = app.navigationBars["넘김과 연습"], keyboard = app.keyboards.firstMatch
        func bottom() -> CGFloat { keyboard.exists ? keyboard.frame.minY : app.frame.maxY }
        func inView() -> Bool { element.exists && element.frame.midY > bar.frame.maxY && element.frame.midY < bottom() }
        var place = field.exists ? field.frame.minY : -.infinity
        for _ in 0..<20 where !inView() {
            let top = bar.frame.maxY, height = bottom() - top
            let start = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: app.frame.midX, dy: top + height * 0.8))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -height * 0.6)),
                        withVelocity: .slow, thenHoldForDuration: 0.1)
            let now = field.exists ? field.frame.minY : -.infinity
            if now.isFinite { XCTAssertLessThan(now, place, "The form went back to the field") }
            place = now
        }
        XCTAssertTrue(inView())
    }

    func testScrollingDownToTheButtonIsNotUndone() throws {
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        try openBlankScore("ko", textSize: "UICTContentSizeCategoryAccessibilityXXXL")
        XCUIDevice.shared.orientation = .landscapeLeft
        // The button moves while the screen turns.
        let turned = expectation(for: NSPredicate { [app] _, _ in
            MainActor.assumeIsolated { app.frame.width > app.frame.height }
        }, evaluatedWith: app)
        wait(for: [turned], timeout: 6)
        app.buttons["backing"].tap()
        let options = app.buttons["videoLinkOptions"], link = app.textFields["videoLink"]
        XCTAssertTrue(app.navigationBars["넘김과 연습"].waitForExistence(timeout: 5))
        reach(options)
        options.tap()
        reach(link)
        link.tap()
        // The reason is a new row below the field. It is measured only once it is scrolled into view.
        link.typeText("abc\n")
        expectInView(link)
        dragUp(to: app.buttons["addVideo"], past: link)
        shot("scrolled-to-button")
    }

    func testLinkStaysInViewWhereTheWholeFormDoesNotFit() throws {
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        for size in [nil, "UICTContentSizeCategoryAccessibilityXXXL"] {
            XCUIDevice.shared.orientation = .portrait
            try openBlankScore("ko", textSize: size)
            app.buttons["backing"].tap()
            let options = app.buttons["videoLinkOptions"], link = app.textFields["videoLink"]
            XCTAssertTrue(app.navigationBars["넘김과 연습"].waitForExistence(timeout: 5))
            reach(options)
            options.tap()
            reach(link)
            link.tap()
            expectInView(link)
            XCUIDevice.shared.orientation = .landscapeLeft
            let turned = expectation(for: NSPredicate { [app] _, _ in
                MainActor.assumeIsolated { app.frame.width > app.frame.height }
            }, evaluatedWith: app)
            wait(for: [turned], timeout: 6)
            expectInView(link)
            link.typeText("abc\n")
            expectInView(link)
            XCTAssertEqual(app.alerts.count, 0)
            // Correcting the link must not carry the field away either.
            retype(link, "https://youtu.be/M7lc1UVf-VE")
            expectInView(link)
            shot(size == nil ? "link-landscape" : "link-landscape-large")
        }
    }

    func testWrongVideoLinkIsExplainedInPlaceAndKeepsWhatWasTyped() throws {
        try openBlankScore("ko")
        app.buttons["backing"].tap()
        let options = app.buttons["videoLinkOptions"]
        XCTAssertTrue(options.waitForExistence(timeout: 5))
        options.tap()
        let link = app.textFields["videoLink"], name = app.textFields["videoName"], add = app.buttons["addVideo"]
        let problem = app.descendants(matching: .any)["videoLinkProblem"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 4))
        link.tap()
        link.typeText("abc")
        // The whole form stays above the keyboard.
        XCTAssertTrue(add.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(name.isHittable)
        XCTAssertLessThanOrEqual(add.frame.maxY, app.keyboards.firstMatch.frame.minY)
        name.tap()
        name.typeText("Take 1")
        add.tap()
        XCTAssertTrue(problem.waitForExistence(timeout: 4))
        XCTAssertEqual(app.alerts.count, 0)
        XCTAssertFalse(app.buttons["allowYouTube"].exists, "A wrong link must not ask for consent")
        XCTAssertEqual(link.value as? String, "abc")
        shot("wrong-link")
        let clear = app.buttons["clearVideoLink"]
        XCTAssertGreaterThan(min(clear.frame.width, clear.frame.height), 43.5)
        clear.tap()
        XCTAssertTrue(problem.waitForNonExistence(timeout: 4))
        XCTAssertFalse(add.isEnabled)
        link.typeText("https://youtu.be/M7lc1UVf-VE")
        XCTAssertFalse(problem.exists)
        XCTAssertEqual(name.value as? String, "Take 1")
        add.tap()
        XCTAssertTrue(app.buttons["denyYouTube"].waitForExistence(timeout: 5))
        app.buttons["denyYouTube"].tap()
        XCTAssertTrue(options.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'backing.'")).count, 0)
        XCTAssertFalse(app.webViews.firstMatch.exists)
    }

    func testTrackNameUsesTheWholeRowWithTheLargestText() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let audio = folder.appending(path: "segno-walk.wav")
        try TestTabs.silence(seconds: 34).write(to: audio)
        app.launchEnvironment["TABTURN_TEST_AUDIO"] = audio.path
        try openBlankScore("ko", textSize: "UICTContentSizeCategoryAccessibilityXXXL")
        app.buttons["backing"].tap()
        let track = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'backing.'")).firstMatch
        let more = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'backingMore.'")).firstMatch
        reach(more)
        shot("track-large")
        XCTAssertGreaterThan(more.frame.minY - track.frame.maxY, 7.5)
        XCTAssertGreaterThan(track.frame.width, app.frame.width * 0.75)
        XCTAssertGreaterThan(min(more.frame.width, more.frame.height), 43.5)
        XCTAssertTrue(more.label.contains("segno-walk"), more.label)
    }

    private func checkLocalizedPractice(_ language: String, page: String, heading: String) throws {
        try startUnaccompanied(language)
        XCTAssertTrue(app.staticTexts[page].exists)
        app.buttons["finishRecording"].tap()
        let practice = app.buttons["practiceMedia"]
        XCTAssertTrue(practice.waitForExistence(timeout: 4))
        shot("replay-\(language)")
        practice.tap()
        XCTAssertTrue(app.navigationBars[heading].waitForExistence(timeout: 5))
        XCTAssertFalse(app.webViews.firstMatch.exists)
        shot("saved-\(language)")
        app.buttons["videoSearch"].tap()
        XCTAssertTrue(app.buttons["denyYouTube"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.webViews.firstMatch.exists)
        shot("consent-\(language)")
        app.buttons["denyYouTube"].tap()
        XCTAssertTrue(app.navigationBars[heading].waitForExistence(timeout: 5))
        app.buttons["useScore"].tap()
        XCTAssertTrue(practice.waitForExistence(timeout: 4))
        XCTAssertFalse(app.webViews.firstMatch.exists)
    }

    /// Imports one drawn sheet for each title and ends on the covers.
    private func openShelf(_ titles: [String]) throws {
        continueAfterFailure = false
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for title in titles {
            let url = folder.appending(path: title + ".pdf")
            try writeScore(to: url)
            launchScore("ko", url: url)
            app.terminate()
        }
        app.launchEnvironment["TABTURN_TEST_OPEN_PDF"] = nil
        app.launchArguments += ["-libraryCovers", "YES"]
        app.launch()
        XCTAssertTrue(shelfScores.firstMatch.waitForExistence(timeout: 14))
        XCTAssertTrue(shelfScores.firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 10))
        XCTAssertEqual(shelfScores.count, titles.count)
    }

    private var shelfScores: XCUIElementQuery { app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'open.'")) }

    private func onShelf(_ title: String) -> XCUIElement {
        shelfScores.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    private func moreButton(of score: XCUIElement) -> XCUIElement { app.buttons["more." + score.identifier.dropFirst(5)] }

    func testDeletingNamesHowManyScoresAreChosenInTheList() throws {
        try openShelf(["Count A", "Count B"])
        let first = onShelf("Count A"), second = onShelf("Count B")
        moreButton(of: second).tap()
        app.buttons["toggleFavorite"].tap()
        app.buttons["selectScores"].tap()
        let delete = app.buttons["deleteSelected"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        XCTAssertFalse(delete.isEnabled)
        first.tap()
        XCTAssertEqual(delete.label, "1개 삭제")
        second.tap()
        XCTAssertEqual(delete.label, "2개 삭제")
        XCTAssertTrue(app.staticTexts["2개 선택"].exists)
        func question() -> String {
            delete.tap()
            let alert = app.alerts.firstMatch
            XCTAssertTrue(app.buttons["confirmDelete"].firstMatch.waitForExistence(timeout: 5))
            let words = alert.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: "\n")
            alert.buttons["취소"].firstMatch.tap()
            XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
            return words
        }
        let both = question()
        XCTAssertTrue(both.contains("Count A") && both.contains("Count B"), both)

        // A score that leaves the list is no longer chosen, also when the list comes back.
        app.buttons["favoritesOnly"].tap()
        XCTAssertTrue(first.waitForNonExistence(timeout: 5))
        XCTAssertEqual(delete.label, "1개 삭제")
        XCTAssertTrue(app.staticTexts["1개 선택"].exists)
        let filtered = question()
        XCTAssertTrue(filtered.contains("Count B") && !filtered.contains("Count A"), filtered)
        app.buttons["allScores"].tap()
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertFalse(first.isSelected)
        XCTAssertTrue(second.isSelected)
        let last = question()
        XCTAssertTrue(last.contains("Count B") && !last.contains("Count A"), last)
        XCTAssertTrue(first.waitForExistence(timeout: 5) && second.exists)
        XCTAssertFalse(app.images["paper"].exists)
    }

    func testACoverAndItsMenuAreSeparateAndSayWhichScore() throws {
        try openShelf(["Twin", "Twin"])
        let score = onShelf("Twin (1/2)")
        XCTAssertTrue(onShelf("Twin (2/2)").exists)
        let more = moreButton(of: score)
        XCTAssertEqual(more.label, "Twin (1/2), 악보 더보기")
        let menu = more.frame
        func tap(_ x: CGFloat, _ y: CGFloat) {
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y)).tap()
        }
        tap(menu.minX - 4, menu.midY)
        XCTAssertFalse(app.images["paper"].waitForExistence(timeout: 1))
        XCTAssertFalse(app.buttons["toggleFavorite"].exists)
        tap(menu.minX + 2, menu.midY)
        XCTAssertTrue(app.buttons["toggleFavorite"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["Twin (1/2)"].firstMatch.exists)
        tap(app.frame.midX, 90)
        XCTAssertTrue(app.buttons["toggleFavorite"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.images["paper"].exists)
        tap(menu.minX - 10, menu.midY)
        XCTAssertTrue(app.images["paper"].waitForExistence(timeout: 10))
    }

    func testEveryCornerOfTheClearButtonClearsTheSearch() throws {
        try openShelf(["Corner A"])
        let field = app.textFields["scoreSearch"], clear = app.buttons["clearSearch"]
        for (right, bottom) in [(false, false), (true, false), (false, true), (true, true)] {
            field.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
            field.typeText("zz")
            XCTAssertTrue(onShelf("Corner A").waitForNonExistence(timeout: 5))
            XCTAssertTrue(clear.wait(for: \.isHittable, toEqual: true, timeout: 5))
            let box = clear.frame
            XCTAssertGreaterThanOrEqual(min(box.width, box.height), 43.9)
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: right ? box.maxX - 3 : box.minX + 3, dy: bottom ? box.maxY - 3 : box.minY + 3)).tap()
            XCTAssertTrue(clear.waitForNonExistence(timeout: 5), "right \(right) bottom \(bottom)")
            XCTAssertTrue(onShelf("Corner A").waitForExistence(timeout: 5))
            XCTAssertNotEqual(field.value as? String, "zz")
        }
    }

    func testTheWholeSearchBoxStartsTypingAndNoResultOffersAWayOut() throws {
        try openShelf(["Search A"])
        let field = app.textFields["scoreSearch"]
        XCTAssertEqual(field.label, "악보 검색")
        // The box is 44 points high around its symbol. This is 3 points inside its upper edge.
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: field.frame.midX, dy: app.images["magnifyingglass"].frame.midY - 19)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        field.typeText("zzzz")
        XCTAssertEqual(field.label, "악보 검색")
        XCTAssertEqual(field.value as? String, "zzzz")
        let all = app.buttons["전체 악보 보기"]
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(all.frame.height, 48)
        all.tap()
        XCTAssertTrue(onShelf("Search A").waitForExistence(timeout: 5))
        XCTAssertNotEqual(field.value as? String, "zzzz")
    }
}
