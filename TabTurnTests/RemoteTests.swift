import SwiftUI
import XCTest
@testable import TabTurn

final class RemoteTests: XCTestCase {
    // Starts at the key received by SwiftUI. ReadingTests exercises event delivery separately.
    @MainActor func testPedalKeysTurnOnePageAndRespectSavedBindings() async throws {
        let score = try await arrangedScore(.horizon)
        let book = Repertoire()
        book.open(score)
        book.changeMode(fixed: true)
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let bindings = RemoteBindings(defaults: defaults)
        let keys: [(KeyEquivalent, Int)] = [
            (.rightArrow, 1), (.pageDown, 2), (.pageUp, 1), (.leftArrow, 0),
            (.downArrow, 1), (.space, 2), (.return, 3), (.upArrow, 2)
        ]
        let size = CGSize(width: 466, height: 678)
        for (key, page) in keys {
            let button = try XCTUnwrap(RemoteButton.keyboard(key))
            XCTAssertTrue(book.perform(bindings[button], size: size))
            XCTAssertEqual(book.layout(for: size).index, page, "\(button)")
        }
        let right = try XCTUnwrap(RemoteButton.keyboard(.rightArrow))
        bindings[right] = .previous
        let restored = RemoteBindings(defaults: defaults)
        XCTAssertTrue(book.perform(restored[right], size: size))
        XCTAssertEqual(book.layout(for: size).index, 1)
        restored[right] = .playPause
        XCTAssertFalse(book.perform(restored[right], size: size))
        XCTAssertFalse(book.backing?.playing == true)
        XCTAssertEqual(book.layout(for: size).index, 1)
        restored.reset()
        XCTAssertTrue(book.perform(restored[right], size: size))
        XCTAssertEqual(book.layout(for: size).index, 2)
    }

    @MainActor func testVolumeCanReverseOrAdvanceInEitherDirectionAndIgnoreIdenticalReadings() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let bindings = RemoteBindings(defaults: defaults)
        let plus = try XCTUnwrap(RemoteButton.volume(from: 0.5, to: 0.5625))
        let minus = try XCTUnwrap(RemoteButton.volume(from: 0.5625, to: 0.5))
        XCTAssertNil(RemoteButton.volume(from: 1, to: 1))
        XCTAssertFalse(bindings.usesVolume)
        bindings[.volumeUp] = .previous
        bindings[.volumeDown] = .next
        XCTAssertFalse(bindings.usesVolume)
        bindings.volumeEnabled = true
        let restored = RemoteBindings(defaults: defaults)
        XCTAssertEqual(restored[plus].step, -1)
        XCTAssertEqual(restored[minus].step, 1)
        restored[.volumeUp] = .next
        XCTAssertEqual([plus, minus].compactMap { restored[$0].step }, [1, 1])
        restored[.volumeDown] = .off
        XCTAssertNil(restored[minus].step)
        XCTAssertTrue(restored.usesVolume)
        restored.volumeEnabled = false
        XCTAssertFalse(RemoteBindings(defaults: defaults).usesVolume)
        XCTAssertEqual(restored[plus], .next)
        restored.reset()
        XCTAssertFalse(RemoteBindings(defaults: defaults).usesVolume)
    }

    @MainActor func testResetIsOfferedOnlyWhileAButtonDiffersFromItsDefault() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let bindings = RemoteBindings(defaults: defaults)
        XCTAssertFalse(bindings.isChanged)
        bindings[.right] = .previous
        XCTAssertTrue(bindings.isChanged)
        bindings[.right] = .next
        XCTAssertFalse(bindings.isChanged, "The default was picked by hand")
        bindings.volumeEnabled = true
        XCTAssertTrue(bindings.isChanged)
        bindings.volumeEnabled = false
        bindings[.volumeUp] = .next
        XCTAssertTrue(bindings.isChanged)
        bindings.reset()
        XCTAssertFalse(bindings.isChanged)
        let restored = RemoteBindings(defaults: defaults)
        XCTAssertFalse(restored.volumeEnabled)
        for button in RemoteButton.allCases { XCTAssertEqual(restored[button], button.standard, "\(button)") }
    }

    @MainActor func testVideoSuppressesVolumeWithoutChangingSavedButtonsOrKeyboard() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let bindings = RemoteBindings(defaults: defaults)
        bindings[.volumeUp] = .next
        bindings[.volumeDown] = .previous
        bindings[.enter] = .playPause
        bindings.volumeEnabled = true
        let existing = RemoteBindings(defaults: defaults)
        XCTAssertTrue(existing.acceptsVolume(videoOpen: false))
        XCTAssertFalse(existing.acceptsVolume(videoOpen: true))
        XCTAssertEqual(existing[.right], .next)
        XCTAssertEqual(existing[.enter], .playPause)
        XCTAssertTrue(existing.acceptsVolume(videoOpen: false))
        XCTAssertEqual(existing[.volumeUp], .next)
        XCTAssertEqual(existing[.volumeDown], .previous)
        existing.volumeEnabled = false
        XCTAssertFalse(existing.acceptsVolume(videoOpen: false))
    }
}
