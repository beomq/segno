import SwiftUI

/// A cover with its text, less the corner at the bottom right that belongs to the more menu.
struct CoverOpenArea: Shape {
    let corner: CGSize

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.addRect(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height - corner.height))
            path.addRect(CGRect(x: rect.minX, y: rect.maxY - corner.height, width: rect.width - corner.width, height: corner.height))
        }
    }
}

struct MyScores: View {
    let book: Repertoire
    @Binding var showingSettings: Bool
    /// The Duo's strip under the clock holds the tools, as it does in the reader.
    let side: Bool
    @AppStorage("libraryCovers") private var showingCovers = true
    @State private var selecting = false
    @State private var selection: Set<UUID> = []
    @State private var renaming: SavedScore?
    @State private var newTitle = ""
    @State private var renameFailure: String?
    @FocusState private var searching: Bool

    var body: some View {
        NavigationStack {
            Group {
                if let failure = book.listFailure {
                    ContentUnavailableView {
                        Label(localized("Couldn’t load your scores"), systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(failure).font(.body).foregroundStyle(.primary)
                    } actions: {
                        wayOut(localized("Try again")) { Task { await book.loadScores() } }
                    }
                } else if book.scores.isEmpty && book.loading {
                    Color(uiColor: .systemBackground)
                } else if book.scores.isEmpty {
                    ViewThatFits(in: .vertical) {
                        welcome
                        ScrollView { welcome.frame(maxWidth: .infinity) }
                    }.padding(.horizontal, 20)
                } else {
                    let results = book.shelf.matches(book.scores)
                    // The heading, the button and the question all speak of the same scores.
                    let chosen = results.filter { selection.contains($0.id) }
                    VStack(spacing: 0) {
                        // Keep the text field outside the scrolling content. Typing must not
                        // replace the first responder while the filtered scores change.
                        libraryHeader(chosen: chosen.count).padding(.horizontal, 20).padding(.bottom, 10)
                        if !selecting && !searching {
                            SyncAttentionLink(book: book)
                        }
                        if showingCovers { covers(results) } else { list(results) }
                    }
                    .background(Color(uiColor: .systemGroupedBackground))
                    .safeAreaInset(edge: .bottom) {
                        if selecting {
                            Button(role: .destructive) {
                                book.pendingRemoval = chosen
                            } label: {
                                Label(chosen.isEmpty ? localized("Delete selected scores") : localized("Delete %1$@", chosen.count),
                                      systemImage: "trash")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .disabled(chosen.isEmpty)
                            .accessibilityIdentifier("deleteSelected")
                            .padding(.horizontal).background(.bar)
                        }
                    }
                    .onChange(of: book.scores.map(\.id)) { _, ids in
                        selection.formIntersection(ids)
                        if selection.isEmpty { selecting = false }
                    }
                    // Another filter takes scores off the list. They must not stay chosen out of sight.
                    .onChange(of: results.map(\.id)) { _, ids in selection.formIntersection(ids) }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .alert(localized("Rename score"), isPresented: Binding(
                get: { renaming != nil }, set: { if !$0 { renaming = nil } }
            ), presenting: renaming) { score in
                TextField(localized("Score name"), text: $newTitle)
                Button(localized("Cancel"), role: .cancel) {}
                Button(localized("Save")) {
                    let name = newTitle
                    Task {
                        do { try await book.rename(score, to: name) }
                        catch {
                            renameFailure = error.localizedDescription
                            renaming = score
                        }
                    }
                }.disabled(newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } message: { _ in
                if let renameFailure { Text(renameFailure) }
            }
            .toolbar {
                if #available(iOS 27.1, *), side {
                    sideTools
                } else {
                    ToolbarItem(placement: .topBarLeading) { settingsTool }
                    if !book.scores.isEmpty && !selecting {
                        ToolbarItem(placement: .topBarTrailing) { importTool }
                    }
                }
            }
        }
    }

    @available(iOS 27.1, *)
    @ToolbarContentBuilder private var sideTools: some ToolbarContent {
        if !book.scores.isEmpty {
            if !selecting {
                ToolbarItem(placement: .topBarTrailing) { importTool }.axisBehavior(.verticalPreferred)
            }
            if book.listFailure == nil {
                if !selecting {
                    ToolbarItem(placement: .topBarTrailing) { layoutTool }.axisBehavior(.verticalPreferred)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: toggleSelecting) { if selecting { ReaderTool.cancel } else { ReaderTool.select } }
                        .accessibilityIdentifier("selectScores")
                }.axisBehavior(.verticalPreferred)
            }
        }
        ToolbarItem(placement: .topBarTrailing) { settingsTool }.axisBehavior(.verticalPreferred)
    }

    private var settingsTool: some View {
        Button { showingSettings = true } label: { ReaderTool.settings }
            .accessibilityLabel(localized("Settings"))
            .accessibilityIdentifier("settings")
    }

    private var importTool: some View {
        Button { book.choosingFile = true } label: { ReaderTool.addPDF }
            .accessibilityLabel(localized("Import score"))
            .accessibilityIdentifier("importPDF")
    }

    private var layoutTool: some View {
        Button { showingCovers.toggle() } label: {
            if showingCovers { ReaderTool.list } else { ReaderTool.covers }
        }
        .accessibilityLabel(showingCovers ? localized("List view") : localized("Cover view"))
        .accessibilityIdentifier("libraryLayout")
    }

    private func toggleSelecting() {
        selection.removeAll()
        selecting.toggle()
    }

    private var welcome: some View {
        VStack(spacing: 15) {
            SegnoMark(size: 82)
            Text(localized("Add your first score")).font(.title2.bold())
            Text(localized("Choose a score in Files.\nSegno leaves your original PDF untouched."))
                .multilineTextAlignment(.center)
            importButton.buttonStyle(.borderedProminent).tint(Color.segnoFill).controlSize(.large)
                .padding(.top, 6)
            Text(localized("Only import scores you have the right to use.\nThe developer doesn’t receive your scores or audio."))
                .font(.footnote).multilineTextAlignment(.center)
            NavigationLink { RightsNotice() } label: {
                Text(localized("Copyright & Privacy")).frame(minHeight: 44).contentShape(Rectangle())
            }
                .font(.subheadline).accessibilityIdentifier("welcomeRights")
        }
        .padding(.vertical, 12)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func libraryHeader(chosen: Int) -> some View {
        @Bindable var shelf = book.shelf
        return VStack(spacing: 8) {
            if !searching {
                HStack(spacing: 8) {
                    Text(selecting ? localized("Selected · %1$@", chosen) : localized("My scores")).font(.title.bold())
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    if !side {
                        if !selecting { layoutTool }
                        Button(action: toggleSelecting) {
                            Text(selecting ? localized("Cancel") : localized("Select"))
                                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("selectScores")
                    }
                }
                .frame(minHeight: 44)
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                // The hint is as dark as typed text, so only its weight tells the two apart.
                // Inside a prompt the style .primary means the pale prompt color. Color.primary is the text color.
                TextField(text: $shelf.search, prompt: Text(localized("Title or artist")).font(.body).foregroundStyle(Color.primary)) {
                    Text(localized("Search scores"))
                }
                .font(.body.weight(.semibold))
                .accessibilityLabel(localized("Search scores"))
                .focused($searching).autocorrectionDisabled().textInputAutocapitalization(.never)
                .submitLabel(.search)
                .accessibilityIdentifier("scoreSearch")
                if searching || !shelf.search.isEmpty {
                    Button {
                        shelf.search = ""
                        searching = false
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Color.accentColor)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel(localized("Clear search")).accessibilityIdentifier("clearSearch")
                }
            }
            .padding(.leading, 12).frame(minHeight: 44)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 13))
            // The field itself is only as high as its text.
            .contentShape(Rectangle()).onTapGesture { searching = true }
            .disabled(selecting)
            HStack(spacing: 8) {
                filterButton(.all, id: "allScores")
                filterButton(.favorites, id: "favoritesOnly")
                filterButton(.recent, id: "recentScores")
            }
        }
    }

    private func filterButton(_ filter: LibraryShelf.Filter, id: String) -> some View {
        let active = book.shelf.filter == filter
        return Button {
            searching = false
            book.shelf.filter = filter
        } label: {
            HStack(spacing: 4) {
                // It keeps its place when hidden, so that no name moves when another filter is chosen.
                Image(systemName: "checkmark").font(.caption2.bold())
                    .opacity(active ? 1 : 0).accessibilityHidden(true)
                Text(filter.title).font(.subheadline.weight(active ? .bold : .medium)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(active ? Color.white : .primary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(active ? Color.segnoFill : .clear, in: RoundedRectangle(cornerRadius: 13))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    /// The one thing to do when no score is shown, as large as the button of an empty library.
    private func wayOut(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.borderedProminent).tint(Color.segnoFill).controlSize(.large)
    }

    private var emptyResults: some View {
        ContentUnavailableView {
            if !book.shelf.search.isEmpty {
                Label(localized("No matching scores"), systemImage: "magnifyingglass")
            } else if book.shelf.filter == .favorites {
                Label(localized("Use a score’s More menu to add it to Favorites."), systemImage: "star")
            } else {
                Label(localized("No recently opened scores"), systemImage: "clock")
            }
        } actions: {
            wayOut(localized("Show all scores")) {
                searching = false
                book.shelf.filter = .all
                book.shelf.search = ""
            }
        }
    }

    private func covers(_ results: [SavedScore]) -> some View {
        ScrollView {
            if results.isEmpty {
                emptyResults.padding(.top, 24)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 132, maximum: 210), spacing: 16, alignment: .top)],
                          spacing: 18) {
                    ForEach(results) { tile($0) }
                }
                .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            }
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private func list(_ results: [SavedScore]) -> some View {
        List {
            if results.isEmpty { emptyResults }
            else { ForEach(results) { row($0) } }
        }
        .contentMargins(.top, 2, for: .scrollContent)
        .safeAreaPadding(.trailing, side ? 20 : 0)
        .scrollDismissesKeyboard(.immediately)
    }

    private func details(_ score: SavedScore) -> String {
        let info = score.arrangement != nil ? localized("Playing order applied")
            : score.tab != nil ? localized("Tab · Fit to screen")
            : score.rowSlices.map { localized("Lines · %1$@ · Fit to screen", $0.count) } ?? localized("Sections · %1$@ · Manual turns", score.slices.count)
        return [book.backingLabels[score.id], info].compactMap { $0 }.joined(separator: " · ")
    }

    /// Scores can share a title. Those are numbered, so that a menu can be told from the next one.
    /// The numbers follow the IDs. The order of the list can differ the next time the app starts.
    static func name(of score: SavedScore, among scores: [SavedScore]) -> String {
        let twins = scores.filter { $0.title == score.title }.sorted { $0.id.uuidString < $1.id.uuidString }
        guard twins.count > 1, let index = twins.firstIndex(where: { $0.id == score.id }) else { return score.title }
        return "\(score.title) (\(index + 1)/\(twins.count))"
    }

    /// The whole picture and its text open the score; the more menu sits beside the text, outside the button.
    private func tile(_ score: SavedScore) -> some View {
        let checked = selection.contains(score.id)
        return entry(score) {
            VStack(alignment: .leading, spacing: 8) {
                ScoreCoverView(score: score, covers: book.covers)
                    .overlay(alignment: .topLeading) {
                        if selecting {
                            Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                .font(.title2).foregroundStyle(checked ? Color.accentColor : .secondary)
                                .background(Color(uiColor: .systemBackground), in: Circle())
                                .padding(8)
                        }
                    }
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(score.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                            .lineLimit(2).truncationMode(.middle).multilineTextAlignment(.leading)
                        caption(score).font(.caption).lineLimit(2).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    if !selecting { Color.clear.frame(width: 44, height: 44) }
                }
                .frame(minHeight: 44, alignment: .top)
            }
            // The menu reaches 36 points into the tile. 8 points around it do nothing.
            .contentShape(CoverOpenArea(corner: selecting ? .zero : CGSize(width: 44, height: 52)))
        }
        .overlay(alignment: .bottomTrailing) {
            if !selecting { more(score).offset(x: 8) }
        }
    }

    private func row(_ score: SavedScore) -> some View {
        let checked = selection.contains(score.id)
        return HStack(spacing: 8) {
            entry(score) {
                HStack(spacing: 12) {
                    if selecting {
                        Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                            .font(.title2).foregroundStyle(checked ? Color.accentColor : .secondary)
                    }
                    ScoreCoverView(score: score, covers: book.covers, radius: 8).frame(width: 52)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(score.title).font(.headline).foregroundStyle(.primary).lineLimit(2).truncationMode(.middle)
                        caption(score).font(.subheadline)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 60)
                .contentShape(Rectangle())
            }
            if !selecting { more(score) }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !selecting {
                // This swipe presents a question, not a deletion. Only the alert commits it.
                Button(localized("Delete"), systemImage: "trash") { book.pendingRemoval = [score] }
                    .tint(.red)
                    .accessibilityIdentifier("removeRow")
            }
        }
    }

    private func caption(_ score: SavedScore) -> some View {
        HStack(spacing: 4) {
            if book.shelf.favorites.contains(score.id) {
                Image(systemName: "star.fill").foregroundStyle(Color.segnoGold)
            }
            Text(details(score)).foregroundStyle(.primary)
        }
    }

    private func entry<Label: View>(_ score: SavedScore, @ViewBuilder label: () -> Label) -> some View {
        let checked = selection.contains(score.id)
        return Button {
            if selecting {
                if checked { selection.remove(score.id) } else { selection.insert(score.id) }
            } else { book.open(score) }
        } label: { label() }
        .buttonStyle(.plain)
        .accessibilityLabel("\(Self.name(of: score, among: book.scores)), \(details(score))")
        .accessibilityValue(book.shelf.favorites.contains(score.id) ? localized("Favorites") : "")
        .accessibilityAddTraits(checked ? .isSelected : [])
        .accessibilityIdentifier("open.\(score.id.uuidString)")
        .contextMenu { if !selecting { actions(score) } }
    }

    private func more(_ score: SavedScore) -> some View {
        Menu {
            actions(score)
        } label: {
            Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("\(Self.name(of: score, among: book.scores)), \(localized("More score options"))")
        .accessibilityIdentifier("more.\(score.id.uuidString)")
        // Without a tap target in the gap, SwiftUI forwards the touch to the nearby Open button.
        .background {
            Color.clear.contentShape(Rectangle())
                .onTapGesture { }
                .accessibilityHidden(true)
                .padding(-8)
        }
    }

    @ViewBuilder private func actions(_ score: SavedScore) -> some View {
        let starred = book.shelf.favorites.contains(score.id)
        // The menu covers the score it was opened from, so it says which one that is.
        // Not as the title of a Section: iOS 27 drops the identifiers of the buttons inside one.
        Text(Self.name(of: score, among: book.scores))
        Button(starred ? localized("Remove from Favorites") : localized("Add to Favorites"), systemImage: starred ? "star.slash" : "star") {
            book.shelf.toggle(score.id)
        }.accessibilityIdentifier("toggleFavorite")
        Button(localized("Rename"), systemImage: "pencil") {
            newTitle = score.title
            renameFailure = nil
            renaming = score
        }.accessibilityIdentifier("renameScore")
        if score.tab == nil {
            Button(localized("Make a copy"), systemImage: "plus.square.on.square") {
                book.add(score.url, copyOf: score, openAfterImport: false)
            }.accessibilityIdentifier("duplicateScore")
        }
        Divider()
        Button(localized("Delete"), systemImage: "trash", role: .destructive) { book.pendingRemoval = [score] }
    }

    private var importButton: some View {
        Button { book.choosingFile = true } label: { Label(localized("Import score"), systemImage: "doc.badge.plus") }
            .accessibilityIdentifier("importPDF")
    }
}
