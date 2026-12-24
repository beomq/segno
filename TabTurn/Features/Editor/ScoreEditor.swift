import SwiftUI

/// Edits the score metadata, leaving the copied PDF intact.
struct ScoreEditor: View {
    let score: SavedScore
    let onSave: (SavedScore) async throws -> Void

    @State private var draft: ArrangementDraft
    @State private var source: SlicePreview.Source?
    @State private var sourceFailed = false
    @State private var target = ArrangementDraft.Boundary.cut
    @State private var saving = false
    @State private var saveError: String?
    @State private var confirmingDiscard = false
    @State private var choosingNeighbor = false
    @State private var dropTarget: UUID?
    @AppStorage("editorGuideSeen") private var guideSeen = false
    @State private var showingGuide = false
    @State private var showingPlayback = false
    @State private var choosingRepeat = false
    @FocusState private var editingTitle: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(score: SavedScore, onSave: @escaping (SavedScore) async throws -> Void) {
        self.score = score
        self.onSave = onSave
        _draft = State(initialValue: ArrangementDraft(score))
    }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let size = proxy.size
                if size.width >= EditorStyle.wideMinimum, size.width >= size.height * EditorStyle.wideAspect {
                    let panel = min(max(size.width * EditorStyle.panelShare, EditorStyle.panelWidth.lowerBound),
                                    EditorStyle.panelWidth.upperBound)
                    wideLayout(panel: panel, short: size.height < EditorStyle.shortHeight)
                } else {
                    compactLayout
                }
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .background(EditorStyle.canvas)
            .disabled(saving)
            .navigationTitle(localized("Edit playing order"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
        }
        .tint(EditorStyle.accent)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .sensoryFeedback(.selection, trigger: draft.selectedID)
        .sensoryFeedback(.impact(weight: .light), trigger: draft.slices.count)
        .task {
            openSource()
            if !guideSeen { showingGuide = true }
        }
        .sheet(isPresented: $showingGuide, onDismiss: { guideSeen = true }) {
            EditingGuide(reviewScan: score.rowSlices != nil || guideSeen)
        }
        .fullScreenCover(isPresented: $showingPlayback) {
            Reader(preview: draft)
        }
        .sheet(isPresented: $choosingRepeat) {
            RepeatRange(draft: draft)
        }
        .alert(localized("Couldn’t save"), isPresented: showingFailure) {
            Button(localized("OK"), role: .cancel) {}
        } message: {
            Text(localized("%1$@ Your edits are still here.", saveError ?? ""))
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(localized("Cancel"), action: cancel)
                .keyboardShortcut(.cancelAction)
                .disabled(saving)
                .accessibilityIdentifier("editorCancel")
                .confirmationDialog(localized("Discard changes?"), isPresented: $confirmingDiscard,
                                    titleVisibility: .visible) {
                    Button(localized("Discard and close"), role: .destructive) { dismiss() }
                        .accessibilityIdentifier("editorDiscard")
                    Button(localized("Keep editing"), role: .cancel) {}
                } message: {
                    Text(localized("Unsaved changes to the title, sections and playing order will be lost."))
                }
        }
        ToolbarItem(placement: .principal) {
            VStack(spacing: 0) {
                Text(localized("Edit playing order")).font(.headline)
                Text(draft.usesRows ? localized("Lines · %1$@ · Fit to screen", draft.slices.count) : localized("Sections · %1$@", draft.slices.count))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("editorCount")
            }
        }
        ToolbarItem(placement: .confirmationAction) {
            if saving {
                ProgressView().accessibilityLabel(localized("Saving"))
            } else {
                Button(localized("Save"), action: save)
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(!draft.canSave || !draft.hasChanges)
                    .accessibilityIdentifier("editorSave")
            }
        }
    }

    private var compactLayout: some View {
        VStack(spacing: EditorStyle.Space.s) {
            titleField
                .frame(maxWidth: EditorStyle.controlsMaxWidth)
                .padding(.horizontal, EditorStyle.Space.l)
                .padding(.top, EditorStyle.Space.s)
            preview
            VStack(spacing: EditorStyle.Space.s) {
                ViewThatFits(in: .horizontal) {
                    adjuster(.row)
                    adjuster(.menu)
                    adjuster(.stacked)
                }
                actions(vertical: false)
            }
            .frame(maxWidth: EditorStyle.controlsMaxWidth)
            .padding(.horizontal, EditorStyle.Space.l)
            sequence(vertical: false)
        }
    }

    private func wideLayout(panel: CGFloat, short: Bool) -> some View {
        HStack(spacing: 0) {
            preview
            Divider().ignoresSafeArea(edges: .bottom)
            VStack(alignment: .leading, spacing: short ? EditorStyle.Space.s : EditorStyle.Space.m) {
                titleField
                ViewThatFits(in: .horizontal) {
                    adjuster(.row)
                    if short { adjuster(.menu) }
                    adjuster(.stacked)
                }
                actions(vertical: true)
                Divider()
                if !short {
                    Text(localized("Playing order"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                sequence(vertical: true)
            }
            .padding(short ? EditorStyle.Space.m : EditorStyle.Space.l)
            .frame(width: panel)
            .background(EditorStyle.surface)
        }
    }

    private var titleField: some View {
        VStack(alignment: .leading, spacing: EditorStyle.Space.xs) {
            HStack(spacing: 4) {
                TextField(localized("Score title"), text: $draft.title, prompt: Text(localized("Score title")))
                    .font(.headline)
                    .submitLabel(.done)
                    .focused($editingTitle)
                    .onSubmit { editingTitle = false }
                    .padding(.horizontal, EditorStyle.Space.m)
                    .frame(minHeight: EditorStyle.target)
                    .background(EditorStyle.fieldFill, in: RoundedRectangle(cornerRadius: EditorStyle.radius))
                    .accessibilityLabel(localized("Score title"))
                    .accessibilityIdentifier("editorTitle")
                if draft.usesRows {
                    Button { editingTitle = false; choosingRepeat = true } label: {
                        Label(localized("Repeats"), systemImage: "repeat").font(.subheadline.bold()).frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("repeatRows")
                } else {
                    Button {
                        guard let source else { return }
                        let paper = score.paper ?? (1...source.pageCount).compactMap { number in
                            source.document.page(at: number).map { PageGeometry($0) }
                        }
                        draft.suggestRows(using: paper)
                        target = .bottom
                    } label: {
                        Label(localized("Split into lines"), systemImage: "rectangle.split.3x1").font(.subheadline.bold()).frame(minHeight: 44)
                    }
                    .disabled(source == nil)
                    .accessibilityIdentifier("suggestRows")
                }
                Button { editingTitle = false; showingGuide = true } label: {
                    Image(systemName: "questionmark.circle").font(.title2).frame(width: 44, height: 44)
                }
                .accessibilityLabel(localized("Editing help"))
                .accessibilityIdentifier("editorHelp")
                Button { editingTitle = false; showingPlayback = true } label: {
                    Image(systemName: "eye").font(.title2).frame(width: 44, height: 44)
                }
                .disabled(source == nil)
                .accessibilityLabel(localized("Preview playing order"))
                .accessibilityIdentifier("editorPlayback")
            }
            if !draft.hasTitle {
                Text(localized("Enter a title to save."))
                    .font(.caption)
                    .foregroundStyle(EditorStyle.destructive)
            }
            if let summary {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("readingSummary")
            }
        }
    }

    private var summary: String? {
        guard draft.usesRows else { return nil }
        let again = draft.slices.count - Set(draft.slices.map(\.regions)).count
        let resting = draft.slices.count { $0.rests == true }
        let parts = [again > 0 ? localized("Repeated lines · %1$@", again) : nil, resting > 0 ? localized("Rest lines · %1$@", resting) : nil]
        return parts.contains { $0 != nil } ? parts.compactMap { $0 }.joined(separator: " · ") : nil
    }

    private var preview: some View {
        SlicePreview(draft: draft, source: source, failed: sourceFailed, target: $target)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private enum AdjusterStyle { case row, menu, stacked }

    private var historyControls: some View {
        HStack(spacing: 0) {
            Button { perform { draft.undo() } } label: {
                Label(localized("Undo"), systemImage: "arrow.uturn.backward")
                    .frame(width: EditorStyle.target, height: EditorStyle.target)
                    .contentShape(Rectangle())
            }
            .disabled(!draft.canUndo)
            .accessibilityIdentifier("undoEdit")
            Button { perform { draft.redo() } } label: {
                Label(localized("Redo"), systemImage: "arrow.uturn.forward")
                    .frame(width: EditorStyle.target, height: EditorStyle.target)
                    .contentShape(Rectangle())
            }
            .disabled(!draft.canRedo)
            .accessibilityIdentifier("redoEdit")
        }
        .labelStyle(.iconOnly)
        .font(.body.weight(.medium))
        .buttonStyle(.borderless)
    }

    @ViewBuilder private func adjuster(_ style: AdjusterStyle) -> some View {
        switch style {
        case .row:
            HStack(spacing: EditorStyle.Space.s) {
                historyControls
                targetPicker.pickerStyle(.segmented).fixedSize()
                Spacer(minLength: EditorStyle.Space.s)
                readout
                stepper
            }
        case .menu:
            HStack(spacing: EditorStyle.Space.s) {
                historyControls
                Menu {
                    targetPicker.pickerStyle(.inline)
                } label: {
                    HStack(spacing: EditorStyle.Space.xs) {
                        Text(target.title).font(.subheadline.weight(.semibold))
                        Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                    }
                    .frame(minHeight: EditorStyle.target)
                }
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityLabel(localized("Edge to adjust"))
                .accessibilityValue(target.title)
                Spacer(minLength: EditorStyle.Space.s)
                readout
                stepper
            }
        case .stacked:
            VStack(spacing: EditorStyle.Space.s) {
                targetPicker.pickerStyle(.segmented)
                HStack(spacing: EditorStyle.Space.s) {
                    historyControls
                    Spacer(minLength: EditorStyle.Space.s)
                    readout
                    stepper
                }
            }
        }
    }

    private var targetPicker: some View {
        Picker(localized("Edge to adjust"), selection: $target) {
            ForEach(ArrangementDraft.Boundary.allCases, id: \.self) { boundary in
                Text(boundary.title).tag(boundary)
            }
        }
        .accessibilityIdentifier("boundaryTarget")
    }

    private var reading: String {
        guard draft.range(for: target) != nil else { return "—" }
        return draft.value(for: target).formatted(.percent.precision(.fractionLength(1)))
    }

    private var readout: some View {
        Text(reading)
            .font(.subheadline.monospacedDigit().weight(.semibold))
            .foregroundStyle(target == .cut ? EditorStyle.cut : EditorStyle.accent)
            .frame(minWidth: EditorStyle.readoutWidth, alignment: .trailing)
            .accessibilityHidden(true)
    }

    private var stepper: some View {
        let range = draft.range(for: target)
        let value = Binding(get: { draft.value(for: target) }, set: { draft.set(target, to: $0) })
        return Stepper(value: value, in: range ?? 0...1, step: ArrangementDraft.step) {
            Text(localized("Fine-tune %1$@", target.title))
        }
        .labelsHidden()
        .disabled(range == nil)
        .accessibilityValue(reading)
        .accessibilityIdentifier("boundaryStepper")
    }

    private func actions(vertical: Bool) -> some View {
        HStack(spacing: EditorStyle.Space.xs) {
            EditorAction(title: localized("Split"), symbol: "scissors", label: localized("Split the section at the selected position"), prominent: true) {
                perform { draft.split() }
            }
            .disabled(!draft.canSplit)
            .accessibilityIdentifier("splitSlice")
            EditorAction(title: localized("Duplicate"), symbol: "plus.square.on.square", label: localized("Duplicate selected section")) {
                perform { draft.duplicate() }
            }
            .disabled(draft.selected == nil)
            .accessibilityIdentifier("duplicateSlice")
            EditorAction(title: localized("Earlier"), symbol: vertical ? "arrow.up" : "arrow.left", label: localized("Move one place earlier")) {
                perform { draft.move(by: -1) }
            }
            .disabled(!draft.canMove(by: -1))
            .accessibilityIdentifier("moveEarlier")
            EditorAction(title: localized("Later"), symbol: vertical ? "arrow.down" : "arrow.right", label: localized("Move one place later")) {
                perform { draft.move(by: 1) }
            }
            .disabled(!draft.canMove(by: 1))
            .accessibilityIdentifier("moveLater")
            EditorAction(title: localized("Merge"), symbol: "rectangle.compress.vertical", label: joinLabel) {
                if draft.canMove(by: -1) && draft.canMove(by: 1) {
                    choosingNeighbor = true
                } else if let partner = draft.joinPartner { join(partner) }
            }
            .confirmationDialog(localized("Which section should be merged?"), isPresented: $choosingNeighbor, titleVisibility: .visible) {
                if let index = draft.selectedIndex {
                    ForEach([index - 1, index + 1].filter { draft.slices.indices.contains($0) }, id: \.self) { neighbor in
                        Button(localized("%1$@ · %2$@", neighbor + 1, draft.slices[neighbor].sourceLabel)) { join(neighbor) }
                    }
                }
                Button(localized("Cancel"), role: .cancel) {}
            }
            .disabled(draft.joinPartner == nil || source == nil)
            .accessibilityIdentifier("joinSlice")
            if draft.usesRows {
                let resting = draft.selected?.rests == true
                EditorAction(title: localized("Rest"), symbol: resting ? "pause.circle.fill" : "pause.circle",
                             label: resting ? localized("Mark this line as played") : localized("Mark this line as a rest")) {
                    perform { draft.toggleRest() }
                }
                .disabled(draft.selected == nil)
                .accessibilityIdentifier("toggleRest")
            }
            EditorAction(title: localized("Delete"), symbol: "trash", label: localized("Delete selected section"), role: .destructive) {
                perform { draft.delete() }
            }
            .disabled(!draft.canDelete)
            .accessibilityIdentifier("deleteSlice")
        }
    }

    private func sequence(vertical: Bool) -> some View {
        ScrollViewReader { proxy in
            ScrollView(vertical ? .vertical : .horizontal, showsIndicators: false) {
                if vertical {
                    LazyVStack(spacing: EditorStyle.Space.s) {
                        orderItems(fill: true)
                        addPage(fill: true)
                    }
                    .padding(.vertical, EditorStyle.Space.xs)
                } else {
                    LazyHStack(spacing: EditorStyle.Space.s) {
                        orderItems(fill: false)
                        addPage(fill: false)
                    }
                    .padding(.horizontal, EditorStyle.Space.l)
                    .padding(.vertical, EditorStyle.Space.s)
                }
            }
            .fixedSize(horizontal: false, vertical: !vertical)
            .onChange(of: draft.selectedIndex) { _, _ in
                guard let id = draft.selectedID else { return }
                withAnimation(motion) { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    private func orderItems(fill: Bool) -> some View {
        ForEach(Array(draft.slices.enumerated()), id: \.element.id) { index, slice in
            let selected = slice.id == draft.selectedID
            Button { select(slice.id) } label: {
                SliceCard(number: index + 1, slice: slice, selected: selected, missing: isMissing(slice), fill: fill)
            }
            .buttonStyle(.plain)
            .overlay {
                if dropTarget == slice.id {
                    RoundedRectangle(cornerRadius: EditorStyle.radius).stroke(EditorStyle.accent, lineWidth: 3)
                }
            }
            .draggable(slice.id.uuidString)
            .dropDestination(for: String.self) { values, _ in
                guard let value = values.first, let id = UUID(uuidString: value) else { return false }
                editingTitle = false
                return withAnimation(motion) { draft.drop(id, onto: slice.id) }
            } isTargeted: { active in
                if active { dropTarget = slice.id }
                else if dropTarget == slice.id { dropTarget = nil }
            }
            .id(slice.id)
            .accessibilityLabel(localized("Section %1$@, %2$@%3$@", index + 1, MusicPage(slice: slice, index: index).label, slice.rests == true ? localized(", rest") : ""))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("order.\(index)")
        }
    }

    @ViewBuilder private func addPage(fill: Bool) -> some View {
        if let source {
            Menu {
                ForEach(1...source.pageCount, id: \.self) { page in
                    Button(localized("Full PDF page %1$@", page)) { perform { draft.insertPage(page) } }
                }
            } label: {
                Label(localized("Add page"), systemImage: "plus")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, EditorStyle.Space.m)
                    .frame(maxWidth: fill ? .infinity : nil, minHeight: EditorStyle.target)
                    .overlay {
                        RoundedRectangle(cornerRadius: EditorStyle.radius)
                            .strokeBorder(EditorStyle.accent, style: StrokeStyle(lineWidth: EditorStyle.hairStroke,
                                                                                  dash: EditorStyle.dash))
                    }
            }
            .accessibilityLabel(localized("Add a page from the PDF"))
            .accessibilityIdentifier("addPage")
        }
    }

    private var motion: Animation? { reduceMotion ? nil : .snappy(duration: EditorStyle.motionDuration) }

    private var joinLabel: String {
        if draft.canMove(by: -1) && draft.canMove(by: 1) { return localized("Merge with previous or next section") }
        guard let partner = draft.joinPartner, let index = draft.selectedIndex else { return localized("Merge adjacent sections") }
        return partner < index ? localized("Merge with previous section") : localized("Merge with next section")
    }

    private func join(_ partner: Int) {
        guard let source else { return }
        perform { draft.join(with: partner, aspect: source.aspect) }
    }

    private var showingFailure: Binding<Bool> {
        Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })
    }

    private func perform(_ change: () -> Void) {
        editingTitle = false
        withAnimation(motion) { change() }
    }

    private func select(_ id: ScoreSlice.ID) {
        perform { draft.select(id) }
    }

    private func isMissing(_ slice: ScoreSlice) -> Bool {
        guard let source else { return false }
        return !slice.isValid(pageCount: source.pageCount)
    }

    private func openSource() {
        guard source == nil, !sourceFailed else { return }
        source = SlicePreview.Source(url: score.url)
        sourceFailed = source == nil
    }

    private func cancel() {
        editingTitle = false
        if draft.hasChanges { confirmingDiscard = true } else { dismiss() }
    }

    private func save() {
        editingTitle = false
        let edited = draft.edited
        saving = true
        Task {
            do {
                try await onSave(edited)
                dismiss()
            } catch {
                saveError = error.localizedDescription
                saving = false
            }
        }
    }
}

private struct RepeatRange: View {
    let draft: ArrangementDraft
    @State private var start: Int
    @State private var end: Int
    @State private var after: Int
    @State private var readingTask: Task<Void, Never>?
    @State private var note: String?
    @Environment(\.dismiss) private var dismiss
    private var reading: Bool { readingTask != nil }

    init(draft: ArrangementDraft) {
        self.draft = draft
        let index = draft.selectedIndex ?? 0
        _start = State(initialValue: index)
        _end = State(initialValue: index)
        _after = State(initialValue: index)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button(action: find) {
                        HStack {
                            Label(localized("Find repeat signs"), systemImage: "wand.and.stars")
                            Spacer()
                            if reading { ProgressView() }
                        }
                    }
                    .accessibilityIdentifier("findRepeats")
                } footer: {
                    Text(note ?? localized("Looks for repeat signs, first endings, D.C., Fine and D.S. al Coda. Detected repeats replace any you added by hand and update the playing order."))
                        .accessibilityIdentifier("findRepeatsNote")
                }
                Section(localized("Lines to repeat")) {
                    picker(localized("First line of range"), value: $start, from: 0)
                    picker(localized("Last line"), value: $end, from: start)
                }
                Section {
                    picker(localized("Insert after this line"), value: $after, from: 0)
                } footer: {
                    Text(localized("After line %1$@, play lines %2$@–%3$@ once more.", after + 1, start + 1, end + 1))
                }
            }
            .onChange(of: start) { if end < start { end = start } }
            .disabled(reading)
            .navigationTitle(localized("Repeat section"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(localized("Cancel")) {
                        cancelReading()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(localized("Add")) {
                        draft.insertRepeat(from: start, through: end, after: after)
                        dismiss()
                    }
                    .disabled(reading)
                    .accessibilityIdentifier("insertRepeat")
                }
            }
        }
        .interactiveDismissDisabled(reading)
        .onDisappear(perform: cancelReading)
    }

    private func find() {
        guard !reading else { return }
        readingTask = Task {
            defer { readingTask = nil }
            do {
                let repeats = try await draft.readSigns(using: { rows, score in
                    try await ScoreLibrary.shared.signs(of: rows, in: score)
                })
                try Task.checkCancellation()
                if repeats > 0 { dismiss() }
                else { note = localized("No repeats found. Kept your playing order and updated only the rest lines.") }
            } catch is CancellationError {
                // Closing the sheet cancels the scan without presenting an error.
            } catch {
                guard !Task.isCancelled else { return }
                note = error.localizedDescription
            }
        }
    }

    private func cancelReading() {
        readingTask?.cancel()
        readingTask = nil
    }

    private func picker(_ title: String, value: Binding<Int>, from: Int) -> some View {
        Picker(title, selection: value) {
            ForEach(from..<draft.slices.count, id: \.self) { i in
                Text(localized("%1$@ · %2$@", i + 1, draft.slices[i].sourceLabel)).tag(i)
            }
        }
    }
}

private struct EditingGuide: View {
    let reviewScan: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if reviewScan {
                        hint("eye", localized("Check the score before playing"),
                             localized("Automatic recognition can miss repeat signs or add extra repeats. Tap the eye icon to compare the line breaks and playing order with the original."),
                             emphasized: true)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(EditorStyle.selectedFill, in: RoundedRectangle(cornerRadius: 14))
                            .accessibilityIdentifier("scanReviewNotice")
                        hint("lock.shield", localized("Your scores and copyright"),
                             localized("Segno leaves the original PDF unchanged and saves the layout and playing order separately. Only import scores you have the right to use. Scores aren’t sent to the developer or used for model training."))
                            .accessibilityIdentifier("scoreRightsNotice")
                    }
                    Text(localized("Select a line below or on the right to highlight it in the PDF. Keep short lines that contain only lyrics, too."))
                        .foregroundStyle(.secondary)
                    hint("rectangle.split.3x1", localized("Arrange by line"), localized("New scores are split into lines automatically. On older copies, tap “Split into lines”. Move an edge to adjust adjacent lines, or tap Merge to remove a break. Lines from different pages can share a screen."))
                    hint("wand.and.stars", localized("Recognize repeat signs"), localized("Segno looks for repeat signs and first endings when you import a score. Even if a repeat starts mid-line, the whole line is shown again. For an existing score, go to Repeats and tap “Find repeat signs”."))
                    hint("backward.end", localized("Return to the beginning"), localized("A clearly marked D.C. in the PDF takes you back to the first line once. If there’s a Fine, the piece ends on that line the second time through."))
                    hint("arrow.uturn.forward", localized("D.S. al Coda"), localized("If each marking appears once in the right order, the score returns to the segno, then jumps from “To Coda” to the coda. For photos or unclear markings, set the order manually."))
                    hint("repeat", localized("Repeat several lines"), localized("In Repeats, choose the first and last lines and where to insert them. Then tap Add."))
                    hint("pause.circle", localized("Mark rests"), localized("Lines with no tab numbers or only lyrics may be marked as rests. Tap Rest to correct a line. When following your marks, a rest won’t trigger an early turn."))
                    hint("rectangle.compress.vertical", localized("Join two pages"), localized("Tap the first card and choose Merge to stack the two pages vertically."))
                    hint("crop", localized("Keep just the part you need"), localized("Choose Top edge and tap near the bottom of page 1. Then choose Bottom edge and tap near the top of page 2. The highlighted area will fit on one screen."))
                    hint("scissors", localized("Split into two screens"), localized("Choose Split point, move the orange line and tap Split. Use − and + for small adjustments."))
                    hint("plus.square.on.square", localized("Create a repeat"), localized("Tap Duplicate to add a copy right after the card. Touch and hold to move it, or tap Earlier or Later."))
                    hint("arrow.uturn.backward", localized("Undo edits"), localized("Use the curved arrows to undo or redo card edits and repeat detection. Undo history is cleared when you close the editor."))
                    hint("eye", localized("Preview before saving"), localized("Tap the eye icon and turn pages as if you were playing. Tap “Back to editor” to return to the selected card."))
                }
                .padding(22)
                .frame(maxWidth: 540, alignment: .leading)
            }
            .navigationTitle(localized("How to edit scores"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(localized("OK")) { dismiss() }.accessibilityIdentifier("guideDone")
                }
            }
        }
    }

    private func hint(_ icon: String, _ title: String, _ instructions: String, emphasized: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.title3).foregroundStyle(EditorStyle.accent).frame(width: 28)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline)
                Text(instructions).font(.subheadline).foregroundStyle(emphasized ? Color.primary : Color.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

enum EditorStyle {
    enum Space {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
    }

    static let accent = Color.accentColor
    /// Behind `paper`-coloured labels.
    static let fill = Color.segnoFill
    static let cut = Color.orange
    static let warning = Color.orange
    static let destructive = Color.red
    static let fillOpacity = 0.12
    static let selectedFill = accent.opacity(fillOpacity)
    static let inactiveFill = Color.secondary.opacity(0.18)
    static let outline = Color.secondary.opacity(0.5)
    static let fieldFill = Color(uiColor: .tertiarySystemFill)
    static let canvas = Color(uiColor: .secondarySystemBackground)
    static let surface = Color(uiColor: .systemBackground)
    static let hairline = Color(uiColor: .separator)
    static let paper = Color.white
    static let dim = Color.black.opacity(0.45)
    static let shadow = Color.black.opacity(0.18)

    static let radius: CGFloat = 12
    static let target: CGFloat = 44
    static let actionHeight: CGFloat = 48
    static let badgeHeight: CGFloat = 22
    static let readoutWidth: CGFloat = 56
    static let glyphSize = CGSize(width: 14, height: 20)
    static let glyphRadius: CGFloat = 2
    static let gripSize = CGSize(width: 36, height: 6)
    static let hairStroke: CGFloat = 1
    static let stroke: CGFloat = 2
    static let dash: [CGFloat] = [4, 3]
    static let shadowRadius: CGFloat = 6
    static let disabledOpacity = 0.35
    static let motionDuration = 0.25
    static let wideMinimum: CGFloat = 580
    static let wideAspect: CGFloat = 0.8
    static let shortHeight: CGFloat = 480
    static let panelShare: CGFloat = 0.36
    static let panelWidth: ClosedRange<CGFloat> = 380...420
    static let controlsMaxWidth: CGFloat = 560
}

private struct EditorAction: View {
    let title: String
    let symbol: String
    let label: String
    var prominent = false
    var role: ButtonRole?
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let tint = role == .destructive ? EditorStyle.destructive : EditorStyle.accent
        Button(role: role, action: action) {
            VStack(spacing: EditorStyle.Space.xxs) {
                Image(systemName: symbol).font(.body.weight(.semibold))
                Text(title)
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(prominent ? EditorStyle.paper : tint)
            .frame(maxWidth: .infinity, minHeight: EditorStyle.actionHeight)
            .background(prominent ? (role == .destructive ? tint : EditorStyle.fill) : tint.opacity(EditorStyle.fillOpacity),
                        in: RoundedRectangle(cornerRadius: EditorStyle.radius))
            .contentShape(RoundedRectangle(cornerRadius: EditorStyle.radius))
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : EditorStyle.disabledOpacity)
        .accessibilityLabel(label)
        .accessibilityShowsLargeContentViewer { Label(label, systemImage: symbol) }
    }
}

private struct SliceCard: View {
    let number: Int
    let slice: ScoreSlice
    let selected: Bool
    let missing: Bool
    let fill: Bool

    var body: some View {
        HStack(spacing: EditorStyle.Space.s) {
            Text("\(number)")
                .font(.caption.bold().monospacedDigit())
                .foregroundStyle(selected ? EditorStyle.paper : Color.primary)
                .padding(.horizontal, EditorStyle.Space.xs)
                .frame(minWidth: EditorStyle.badgeHeight, minHeight: EditorStyle.badgeHeight)
                .background(selected ? EditorStyle.fill : EditorStyle.inactiveFill, in: Capsule())
            PageGlyph(top: slice.top, bottom: slice.bottom)
            VStack(alignment: .leading, spacing: EditorStyle.Space.xxs) {
                Text(slice.sourceLabel)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.primary)
                Text(missing ? localized("Missing page") : Self.range(slice) + (slice.rests == true ? localized(" · Rest") : ""))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(missing ? EditorStyle.warning : Color.secondary)
            }
            .lineLimit(1)
        }
        .padding(.horizontal, EditorStyle.Space.m)
        .padding(.vertical, EditorStyle.Space.s)
        .frame(maxWidth: fill ? .infinity : nil, minHeight: EditorStyle.target, alignment: .leading)
        .background(selected ? EditorStyle.selectedFill : EditorStyle.surface,
                    in: RoundedRectangle(cornerRadius: EditorStyle.radius))
        .overlay {
            RoundedRectangle(cornerRadius: EditorStyle.radius)
                .strokeBorder(selected ? EditorStyle.accent : EditorStyle.hairline,
                              lineWidth: selected ? EditorStyle.stroke : EditorStyle.hairStroke)
        }
        .contentShape(RoundedRectangle(cornerRadius: EditorStyle.radius))
    }

    private static func range(_ slice: ScoreSlice) -> String {
        guard slice.top > 0 || slice.bottom < 1 else { return localized("All") }
        return slice.boundsLabel
    }
}

private struct PageGlyph: View {
    let top: Double
    let bottom: Double

    var body: some View {
        let size = EditorStyle.glyphSize
        RoundedRectangle(cornerRadius: EditorStyle.glyphRadius)
            .strokeBorder(EditorStyle.outline, lineWidth: EditorStyle.hairStroke)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(EditorStyle.accent)
                    .frame(height: max(EditorStyle.hairStroke, size.height * CGFloat(bottom - top)))
                    .offset(y: size.height * CGFloat(top))
                    .padding(.horizontal, EditorStyle.Space.xxs)
            }
            .frame(width: size.width, height: size.height)
            .accessibilityHidden(true)
    }
}
