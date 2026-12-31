import SwiftUI

enum TurnAction: String, CaseIterable {
    case next = "다음 쪽"
    case previous = "이전 쪽"
    case playPause = "반주 재생 / 일시정지"
    case off = "사용 안 함"

    // The raw values are persisted by earlier versions. Only the label changes with language.
    var title: String {
        switch self {
        case .next: localized("Next page")
        case .previous: localized("Previous page")
        case .playPause: localized("Play / Pause")
        case .off: localized("Off")
        }
    }

    var step: Int? {
        switch self {
        case .next: 1
        case .previous: -1
        case .playPause, .off: nil
        }
    }
}

enum RemoteButton: String, CaseIterable {
    case volumeUp, volumeDown
    case right, left, down, up, pageDown, pageUp, space, enter

    var title: String {
        switch self {
        case .volumeUp: localized("Volume up")
        case .volumeDown: localized("Volume down")
        case .right: localized("Right arrow")
        case .left: localized("Left arrow")
        case .down: localized("Down arrow")
        case .up: localized("Up arrow")
        case .pageDown: "Page Down"
        case .pageUp: "Page Up"
        case .space: localized("Space bar")
        case .enter: "Enter"
        }
    }

    var standard: TurnAction {
        switch self {
        case .volumeUp, .volumeDown: .off
        case .left, .up, .pageUp: .previous
        case .right, .down, .pageDown, .space, .enter: .next
        }
    }

    static func keyboard(_ key: KeyEquivalent) -> Self? {
        switch key {
        case .rightArrow: .right
        case .leftArrow: .left
        case .downArrow: .down
        case .upArrow: .up
        case .pageDown: .pageDown
        case .pageUp: .pageUp
        case .space: .space
        case .return: .enter
        default: nil
        }
    }

    static func volume(from old: Float, to new: Float) -> Self? {
        guard old != new else { return nil }
        return new > old ? .volumeUp : .volumeDown
    }
}

@MainActor @Observable
final class RemoteBindings {
    private static let key = "remoteBindings"
    private static let volumeKey = "volumeTurnsEnabled"
    var volumeEnabled: Bool {
        didSet { defaults.set(volumeEnabled, forKey: Self.volumeKey) }
    }
    private let defaults: UserDefaults
    private var custom: [String: String] {
        didSet { defaults.set(custom, forKey: Self.key) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        volumeEnabled = defaults.bool(forKey: Self.volumeKey)
        custom = defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:]
    }

    subscript(button: RemoteButton) -> TurnAction {
        get {
            guard let value = custom[button.rawValue] else { return button.standard }
            if value == "자동 시작 / 일시정지" { return .playPause }
            return TurnAction(rawValue: value) ?? .off
        }
        set { custom[button.rawValue] = newValue.rawValue }
    }

    var usesVolume: Bool { volumeEnabled && (self[.volumeUp] != .off || self[.volumeDown] != .off) }

    /// Disable observation as soon as the video is attached, including during
    /// loading, pauses, buffering and the time before the first recording tap.
    func acceptsVolume(videoOpen: Bool) -> Bool { !videoOpen && usesVolume }

    /// Picking a default by hand is no change. There is nothing to reset then.
    var isChanged: Bool { volumeEnabled || RemoteButton.allCases.contains { self[$0] != $0.standard } }

    func reset() {
        volumeEnabled = false
        custom.removeAll()
    }
}
