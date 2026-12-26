import SwiftUI

struct ScoreMenu: View {
    @Bindable var book: Repertoire
    var iconOnly = false

    var body: some View {
        Menu {
            Button(localized("Show my scores"), systemImage: "books.vertical") { book.showLibrary() }
                .accessibilityIdentifier("library")
            if !book.scores.isEmpty {
                Section(localized("Quick switch")) {
                    ForEach(book.shelf.shortcuts(book.scores)) { score in
                        Button { book.open(score) } label: {
                            title(score.title, selected: score.id == book.selection?.id)
                        }
                        .accessibilityIdentifier("score.\(score.id.uuidString)")
                    }
                }
            }
            Button(localized("Import score"), systemImage: "doc.badge.plus") { book.choosingFile = true }
                .accessibilityIdentifier("importPDF")
            if let selected = book.selection {
                if !book.usingArrangement, selected.tab == nil {
                    Button(localized("Edit playing order"), systemImage: "scissors") { book.editCurrent() }
                        .accessibilityIdentifier("editScore")
                }
                if selected.canRescanCopy {
                    Button(localized("Re-detect lines in a new copy"), systemImage: "doc.viewfinder") { book.rescanCopy() }
                        .accessibilityIdentifier("rescanCopy")
                }
                if selected.tab == nil {
                    Button(localized("Edit a copy"), systemImage: "plus.square.on.square") {
                        book.add(selected.url, copyOf: selected)
                    }
                    .accessibilityIdentifier("editCopy")
                }
                Button(localized("Delete from My scores"), systemImage: "trash", role: .destructive) { book.pendingRemoval = [selected] }
                    .accessibilityIdentifier("deleteScore")
            }
        } label: {
            if iconOnly {
                ReaderTool.scores
            } else {
                HStack(spacing: 4) {
                    ViewThatFits(in: .horizontal) {
                        Text(book.selection?.title ?? localized("My scores"))
                            .fixedSize(horizontal: true, vertical: false)
                        Text(shortTitle)
                            .lineLimit(1).truncationMode(.middle)
                    }.font(.headline)
                    Image(systemName: "chevron.down").font(.caption.bold())
                }.frame(minHeight: 44)
            }
        }
        .accessibilityIdentifier("songs")
        .accessibilityLabel(localized("Switch score, %1$@", book.selection?.title ?? localized("My scores")))
    }

    private var shortTitle: String {
        guard let selected = book.selection else { return localized("My scores") }
        if let song = selected.arrangement, selected.title == "\(song.rawValue) · \(song.artist)" {
            return song.rawValue
        }
        return selected.title
    }

    @ViewBuilder private func title(_ text: String, selected: Bool) -> some View {
        if selected { Label(text, systemImage: "checkmark") } else { Text(text) }
    }
}
