import JavaScriptCore
import XCTest
@testable import TabTurn

@MainActor
final class PerformanceTests: XCTestCase {
    func testVideoOnlySamplesWhilePlayingOrWaitingForASeek() throws {
        let js = try XCTUnwrap(JSContext())
        js.exceptionHandler = { _, error in XCTFail(error?.toString() ?? "Video script error") }
        js.evaluateScript("""
        var state = 2, position = 0, count = 0, pending = {}, serial = 0;
        function setTimeout(fn, ms) { pending[++serial] = fn; return serial; }
        function clearTimeout(id) { delete pending[id]; }
        function tick() { for (const key of Object.keys(pending)) { const fn = pending[key]; delete pending[key]; fn(); } }
        function post(data) { count++; }
        var player = { getPlayerState: () => state, getCurrentTime: () => position,
                       getDuration: () => 100, getPlaybackRate: () => 1, getAvailablePlaybackRates: () => [1] };
        \(VideoPlayerBridge.samplingScript)
        """)
        func pending(_ action: String) -> Int32? {
            js.evaluateScript(action + ";Object.keys(pending).length")?.toInt32()
        }
        XCTAssertEqual(pending("sample(); tick(); tick()"), 0)
        XCTAssertEqual(js.evaluateScript("count")?.toInt32(), 1)
        XCTAssertEqual(pending("state=1; sample(); sample(); tick()"), 1)
        XCTAssertEqual(pending("state=2; sample()"), 0)
        XCTAssertEqual(pending("watchSeek(42); tick()"), 1)
        XCTAssertEqual(pending("watchSeek(80); position=42; tick()"), 1)
        XCTAssertEqual(pending("position=80; tick()"), 0)
        XCTAssertEqual(pending("state=1; sample(); stopSampling(); sample(); tick()"), 0)
    }

    func testPedalAcrossARepeatNeverStartsPlayback() async throws {
        let score = try await ScoreLibrary.shared.importPDF(from: Song.horizon.fixtureURL)
        addTeardownBlock { try await ScoreLibrary.shared.remove(score) }
        let book = Repertoire()
        book.open(score)
        book.changeMode(fixed: true)
        book.position = 11
        let size = CGSize(width: 951, height: 390)
        XCTAssertTrue(book.layout(for: size).current.lines.indices.contains(11))
        XCTAssertFalse(book.perform(.playPause, size: size))
        XCTAssertFalse(book.backing?.playing == true)
        XCTAssertTrue(book.perform(.next, size: size))
        XCTAssertEqual(book.layout(for: size).current.id, 13)
        XCTAssertTrue(book.perform(.previous, size: size))
        XCTAssertEqual(book.layout(for: size).current.id, 11)
    }

    func testChangingOverlapKeepsEachExistingSettingWithoutStartingAClock() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var options = TurnOptions(song: .start, defaults: defaults)
        options.bpm = 103
        options.countIn = 8
        options.overlap = 2
        options.earlyBars = 0
        options.store(for: .start, in: defaults)
        XCTAssertEqual(TurnOptions(song: .start, defaults: defaults), options)
        XCTAssertEqual(TurnOptions(song: .horizon, defaults: defaults), TurnOptions(song: .horizon))
    }

    func testVolumeDuringYouTubeCannotTurnRecordOrPauseUntilTheVideoCloses() async throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        let oldConsent = UserDefaults.standard.object(forKey: YouTubeConsent.key)
        defer {
            defaults.removePersistentDomain(forName: name)
            UserDefaults.standard.set(oldConsent, forKey: YouTubeConsent.key)
        }
        UserDefaults.standard.set(true, forKey: YouTubeConsent.key)
        let bindings = RemoteBindings(defaults: defaults)
        bindings[.volumeUp] = .next
        bindings[.volumeDown] = .previous
        bindings.volumeEnabled = true
        let score = try await ScoreLibrary.shared.importPDF(from: Song.horizon.fixtureURL)
        addTeardownBlock { try await ScoreLibrary.shared.remove(score) }
        let book = Repertoire()
        book.open(score)
        defer { book.showLibrary() }
        let size = CGSize(width: 390, height: 440)
        book.display.options.rowLimit = 1
        let session = try XCTUnwrap(book.backing)
        try session.addVideo("https://youtu.be/M7lc1UVf-VE", title: "테스트")
        let pages = book.layout(for: size).pages
        session.configure(entries: pages.map(\.id), retained: pages.map { $0.id - $0.visibleStart }, responsive: true)
        XCTAssertFalse(book.performVolume(.volumeUp, bindings: bindings, size: size))
        XCTAssertEqual(session.page, 0)
        let player = try XCTUnwrap(session.video)
        player.receive(["revision": 0, "time": 0.0, "length": 180.0, "state": -1])
        XCTAssertTrue(session.videoReady)
        session.update(time: 8, length: 180, running: true)
        XCTAssertFalse(book.performVolume(.volumeUp, bindings: bindings, size: size))
        XCTAssertEqual(session.page, 0)
        XCTAssertNil(session.active?.rowTiming)
        session.recordNextTurn(pageCount: pages.count, wide: false)
        XCTAssertEqual(session.page, 1)
        XCTAssertEqual(session.active?.rowTiming?.times, [1: 8])
        session.update(time: 12, length: 180, running: true)
        for key in [RemoteButton.volumeUp, .volumeDown] {
            XCTAssertFalse(book.performVolume(key, bindings: bindings, size: size))
            XCTAssertEqual(session.page, 1)
            XCTAssertEqual(session.active?.rowTiming?.times, [1: 8])
        }
        bindings[.volumeDown] = .playPause
        XCTAssertFalse(book.performVolume(.volumeDown, bindings: bindings, size: size))
        XCTAssertTrue(session.playing)
        session.pause()
        XCTAssertFalse(book.performVolume(.volumeUp, bindings: bindings, size: size))
        XCTAssertEqual(session.page, 1)
        session.finishVideoSetup()
        XCTAssertTrue(book.performVolume(.volumeUp, bindings: bindings, size: size))
        XCTAssertEqual(session.page, 2)
        XCTAssertEqual(try session.store.loadTiming()?.rows?.times, [1: 8])
        XCTAssertTrue(bindings.volumeEnabled)
    }
}
