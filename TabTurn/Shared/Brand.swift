import SwiftUI

/// Brand colours. Each one is a colour set in the asset catalogue, so light and dark values sit
/// together; text and icon tint is the catalogue's AccentColor.
extension Color {
    /// Behind white labels and glyphs. Darker than the accent in dark mode so the label keeps its contrast.
    static let segnoFill = Color("Fill")
    static let segnoGold = Color("Gold")
    /// The icon's indigo, the same in both appearances. Use cream or gold on it.
    static let segnoInk = Color("Ink")
    static let segnoCream = Color("Cream")
}

/// The name set in Futura, whose circular bowls repeat the two circles of the sign. Futura ships with iOS.
struct SegnoWordmark: View {
    let size: CGFloat

    var body: some View {
        Text(verbatim: "Segno")
            .font(.custom("Futura-Medium", fixedSize: size))
            .kerning(size * 0.02)
    }
}

struct SegnoMark: View {
    let size: CGFloat

    var body: some View {
        Image("SegnoMark")
            .resizable()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.23, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Stable symbols and visible names on both the horizontal bar and the Duo rail.
enum ReaderTool: CaseIterable, View {
    case scores, timing, layout, expand, settings, beginning, media, edit, loop
    case addPDF, list, covers, select, cancel

    var symbol: String {
        switch self {
        case .scores: "rectangle.stack"
        case .timing: "timer"
        case .layout: "rectangle.grid.1x2"
        case .expand: "arrow.up.left.and.arrow.down.right"
        case .settings: "gearshape"
        case .beginning: "backward.end.fill"
        case .media: "play.rectangle"
        case .edit: "slider.horizontal.3"
        case .loop: "repeat"
        case .addPDF: "doc.badge.plus"
        case .list: "list.bullet"
        case .covers: "square.grid.2x2"
        case .select: "checkmark.circle"
        case .cancel: "xmark"
        }
    }

    var caption: String {
        switch self {
        case .scores: localized("Scores")
        case .timing: localized("Timing")
        case .layout: localized("Layout")
        case .expand: localized("Expand")
        case .settings: localized("Settings")
        case .beginning: localized("Rewind")
        case .media: localized("Media")
        case .edit: localized("Adjust")
        case .loop: localized("Loop")
        case .addPDF: localized("Import")
        case .list: localized("List")
        case .covers: localized("Covers")
        case .select: localized("Select")
        case .cancel: localized("Cancel")
        }
    }

    var body: some View { captioned(caption) }

    func captioned(_ caption: String) -> some View {
        VStack(spacing: 2) {
            Image(systemName: symbol).font(.system(size: 18, weight: .medium)).frame(height: 21)
            Text(verbatim: caption)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(width: 45, height: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: caption))
    }
}
