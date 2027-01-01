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

    @MainActor func testReaderTakesEachPedalKeyWithoutAKeyboardAndLeavesShortcutsAlone() {
        let keys: [(UIKeyboardHIDUsage, RemoteButton)] = [
            (.keyboardRightArrow, .right), (.keyboardLeftArrow, .left), (.keyboardDownArrow, .down), (.keyboardUpArrow, .up),
            (.keyboardPageDown, .pageDown), (.keyboardPageUp, .pageUp), (.keyboardSpacebar, .space), (.keyboardReturnOrEnter, .enter)
        ]
        for (code, button) in keys {
            XCTAssertEqual(PedalKeys.KeyView.button(for: code, modifiers: []), button)
            // Arrow keys come with this flag from a real keyboard.
            XCTAssertEqual(PedalKeys.KeyView.button(for: code, modifiers: .numericPad), button)
            for modifier in [UIKeyModifierFlags.command, .control, .alternate, .shift] {
                XCTAssertNil(PedalKeys.KeyView.button(for: code, modifiers: modifier))
            }
        }
        XCTAssertEqual(Set(keys.map(\.1)).union([.volumeUp, .volumeDown]), Set(RemoteButton.allCases))
        XCTAssertNil(PedalKeys.KeyView.button(for: .keyboardA, modifiers: []))
        let view = PedalKeys.KeyView()
        XCTAssertNotNil(view.inputView, "The system would show its own keyboard")
        XCTAssertTrue(view.inputAssistantItem.leadingBarButtonGroups.isEmpty)
        XCTAssertTrue(view.inputAssistantItem.trailingBarButtonGroups.isEmpty)
    }

    @MainActor func testAKeyHeldDownTurnsOnceAndOnlyWhatIsNotTakenGoesOn() {
        let above = PressLog(), view = PedalKeys.KeyView(), right = KeyPress(.keyboardRightArrow), letter = KeyPress(.keyboardA)
        above.addSubview(view)
        var turns = [RemoteButton]()
        view.press = { turns.append($0); return $0 != .left }
        let lost = KeyPress(.keyboardRightArrow)
        view.pressesBegan([lost], with: nil)
        view.pressesBegan([lost], with: nil)
        XCTAssertEqual(turns, [.right], "Still held down")
        // The pedal was disconnected while it was down. Its end never comes, and the next press counts.
        view.pressesBegan([right], with: nil)
        view.pressesBegan([right], with: nil)
        XCTAssertEqual(turns, [.right, .right])
        view.pressesEnded([right], with: nil)
        view.pressesBegan([right], with: nil)
        view.pressesCancelled([right], with: nil)
        view.pressesBegan([right], with: nil)
        view.pressesEnded([right], with: nil)
        XCTAssertEqual(turns, [.right, .right, .right, .right], "Each new press turns")
        XCTAssertEqual(above.heard, [])
        // A letter, and a pedal key that has nothing to do, go on from beginning to end.
        for other in [letter, KeyPress(.keyboardLeftArrow)] {
            view.pressesBegan([other], with: nil)
            view.pressesEnded([other], with: nil)
            view.pressesBegan([other], with: nil)
            view.pressesCancelled([other], with: nil)
        }
        XCTAssertEqual(above.heard, ["began", "ended", "began", "cancelled", "began", "ended", "began", "cancelled"])
    }

    @MainActor func testPedalWaitsBehindADialogAndIsBackWhenItCloses() async throws {
        let root = UIViewController(), above = PressLog(), view = PedalKeys.KeyView()
        above.addSubview(view)
        let window = try show(above, in: root)
        defer { window.isHidden = true }
        var turns = 0
        view.press = { _ in turns += 1; return true }
        view.listening = true
        view.follow()
        await wait("The pedal is not heard") { view.isFirstResponder }
        let dialog = UIAlertController(title: "Speed", message: nil, preferredStyle: .alert)
        dialog.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        await withCheckedContinuation { done in root.present(dialog, animated: false) { done.resume() } }
        view.resignFirstResponder()
        XCTAssertFalse(view.settled(), "It must not take the keys from the dialog, and has to go on trying")
        XCTAssertFalse(view.isFirstResponder)
        view.pressesBegan([KeyPress(.keyboardReturnOrEnter)], with: nil)
        view.pressesBegan([KeyPress(.keyboardSpacebar)], with: nil)
        XCTAssertEqual(turns, 0, "Return and Space belong to the dialog")
        XCTAssertEqual(above.heard, ["began", "began"])
        for code in [UIKeyboardHIDUsage.keyboardRightArrow, .keyboardLeftArrow, .keyboardPageDown, .keyboardPageUp] {
            view.pressesBegan([KeyPress(code)], with: nil)
        }
        XCTAssertEqual(turns, 4, "The music goes on behind the dialog")
        XCTAssertEqual(above.heard.count, 2)
        // Nothing tells the view that the dialog has gone.
        await withCheckedContinuation { done in root.dismiss(animated: false) { done.resume() } }
        await wait("The pedal stays silent after the dialog") { view.isFirstResponder }
        view.pressesBegan([KeyPress(.keyboardReturnOrEnter)], with: nil)
        XCTAssertEqual(turns, 5)
    }

    @MainActor func testPedalKeepsTryingWhenItIsRefusedTheKeys() async throws {
        let root = UIViewController(), view = PedalKeys.KeyView(), holder = Holder()
        let window = try show(view, in: root)
        defer { window.isHidden = true }
        root.view.addSubview(holder)
        await wait("The other view has no focus") { holder.becomeFirstResponder() }
        holder.stays = true
        view.listening = true
        view.follow()
        await wait("It never asked") { holder.asked }
        XCTAssertFalse(view.isFirstResponder)
        holder.stays = false
        await wait("One refusal silenced the pedal") { view.isFirstResponder }
        // A press that was down when the keys went elsewhere is not remembered.
        var turns = 0
        view.press = { _ in turns += 1; return true }
        let down = KeyPress(.keyboardDownArrow)
        view.pressesBegan([down], with: nil)
        view.resignFirstResponder()
        await wait("The keys do not come back") { view.isFirstResponder }
        view.pressesBegan([down], with: nil)
        XCTAssertEqual(turns, 2)
        view.listening = false
        view.follow()
        await wait("It keeps the keys of a closed score") { !view.isFirstResponder }
    }

    @MainActor private func show(_ view: UIView, in root: UIViewController) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = root
        window.makeKeyAndVisible()
        root.view.addSubview(view)
        return window
    }

    @MainActor private func wait(_ failure: String, until done: () -> Bool) async {
        let end = ContinuousClock.now + .seconds(5)
        while !done() {
            guard ContinuousClock.now < end else { return XCTFail(failure) }
            await Task.yield()
        }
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

private final class KeyPress: UIPress {
    private final class Key: UIKey {
        var code = UIKeyboardHIDUsage.keyboardA
        override var keyCode: UIKeyboardHIDUsage { code }
        override var modifierFlags: UIKeyModifierFlags { [] }
    }

    private var pressed: Key?
    override var key: UIKey? { pressed }

    @MainActor convenience init(_ code: UIKeyboardHIDUsage) {
        self.init()
        let key = Key()
        key.code = code
        pressed = key
    }
}

/// Stands where the rest of the app would hear a key.
private final class PressLog: UIView {
    var heard = [String]()
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) { heard.append("began") }
    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) { heard.append("ended") }
    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) { heard.append("cancelled") }
}

/// Has the keys and may refuse to give them up.
private final class Holder: UIView {
    var stays = false
    private(set) var asked = false
    override var canBecomeFirstResponder: Bool { true }
    override var canResignFirstResponder: Bool {
        if stays { asked = true }
        return !stays
    }
}
