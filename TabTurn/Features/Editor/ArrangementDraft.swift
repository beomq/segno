import Foundation
import Observation

@MainActor @Observable
final class ArrangementDraft {
    enum Boundary: CaseIterable, Hashable {
        case top, cut, bottom

        var title: String {
            switch self {
            case .top: localized("Top edge")
            case .cut: localized("Split point")
            case .bottom: localized("Bottom edge")
            }
        }
    }

    nonisolated static let minimumHeight = 0.02
    nonisolated static let step = 0.005

    let original: SavedScore
    var title: String
    private(set) var slices: [ScoreSlice]
    private(set) var usesRows: Bool
    private var printedTempo: PrintedTempo?
    private var printedMeter: ScoreMeter?
    private(set) var selectedIndex: Int?
    private(set) var cut = 0.5

    private struct Snapshot {
        let slices: [ScoreSlice]
        let usesRows: Bool
        let printedTempo: PrintedTempo?
        let printedMeter: ScoreMeter?
        let selectedIndex: Int?
        let cut: Double
    }

    private var undoHistory: [Snapshot] = []
    private var redoHistory: [Snapshot] = []
    private var historyDepth = 0
    private var groupStart: Snapshot?

    init(_ score: SavedScore) {
        original = score
        title = score.title
        usesRows = score.rowSlices != nil
        printedTempo = score.printedTempo
        printedMeter = score.printedMeter
        slices = score.rowSlices ?? score.slices
        if !slices.isEmpty { focus(0) }
    }

    var selectedID: ScoreSlice.ID? { selected?.id }
    var selected: ScoreSlice? { selectedIndex.map { slices[$0] } }
    var hasTitle: Bool { !trimmedTitle.isEmpty }
    var canSave: Bool { hasTitle && !slices.isEmpty }
    var hasChanges: Bool { title != original.title || edited != original }
    var canUndo: Bool { historyDepth == 0 && !undoHistory.isEmpty }
    var canRedo: Bool { historyDepth == 0 && !redoHistory.isEmpty }

    private var snapshot: Snapshot {
        Snapshot(slices: slices, usesRows: usesRows, printedTempo: printedTempo,
                 printedMeter: printedMeter, selectedIndex: selectedIndex, cut: cut)
    }

    /// Pair around one UI gesture, including its final update. Groups may nest.
    /// Do not keep a group open across an await; scans commit after cancellation checks.
    func beginHistoryGroup() {
        if historyDepth == 0 { groupStart = snapshot }
        historyDepth += 1
    }

    func endHistoryGroup() {
        guard historyDepth > 0 else { return }
        historyDepth -= 1
        guard historyDepth == 0, let before = groupStart else { return }
        groupStart = nil
        // Navigation and cut positioning alone do not edit the arrangement.
        guard before.slices != slices || before.usesRows != usesRows ||
              before.printedTempo != printedTempo || before.printedMeter != printedMeter else { return }
        undoHistory.append(before)
        redoHistory.removeAll()
        trimHistory(keepingUndo: true)
    }

    func undo() {
        guard canUndo, let before = undoHistory.popLast() else { return }
        redoHistory.append(snapshot)
        restore(before)
        trimHistory(keepingUndo: false)
    }

    func redo() {
        guard canRedo, let after = redoHistory.popLast() else { return }
        undoHistory.append(snapshot)
        restore(after)
        trimHistory(keepingUndo: true)
    }

    private func restore(_ state: Snapshot) {
        slices = state.slices
        usesRows = state.usesRows
        printedTempo = state.printedTempo
        printedMeter = state.printedMeter
        selectedIndex = state.selectedIndex
        cut = state.cut
    }

    private func trimHistory(keepingUndo: Bool) {
        // Count both stacks. Keep the nearest destination even if one score alone
        // exceeds the slot budget, so a huge edit can still be undone/redone.
        while undoHistory.count + redoHistory.count > 1,
              undoHistory.count + redoHistory.count > 30
                || undoHistory.reduce(0, { $0 + $1.slices.count })
                    + redoHistory.reduce(0, { $0 + $1.slices.count }) > 20_000 {
            if !undoHistory.isEmpty && (!keepingUndo || undoHistory.count > 1) {
                undoHistory.removeFirst()
            } else {
                redoHistory.removeFirst()
            }
        }
    }

    var edited: SavedScore {
        var score = original
        score.title = trimmedTitle
        score.printedTempo = printedTempo
        score.printedMeter = printedMeter
        if usesRows { score.rowSlices = slices }
        else { score.slices = slices }
        return score
    }

    func suggestRows(using paper: [PageGeometry]) {
        guard !usesRows else { return }
        beginHistoryGroup()
        defer { endHistoryGroup() }
        slices = PDFLayout.suggestedRows(slices, paper: paper)
        usesRows = true
        focus(0)
    }

    func hasSeam(after index: Int) -> Bool {
        guard usesRows, slices.indices.contains(index), slices.indices.contains(index + 1) else { return false }
        let a = slices[index], b = slices[index + 1]
        return a.stack == nil && b.stack == nil && a.page == b.page && a.bottom == b.top
    }

    func moveSeam(after index: Int, to value: Double) {
        guard hasSeam(after: index), value >= slices[index].top + Self.minimumHeight,
              value <= slices[index + 1].bottom - Self.minimumHeight else { return }
        beginHistoryGroup()
        defer { endHistoryGroup() }
        slices[index].bottom = value
        slices[index + 1].top = value
        if let selectedIndex { focus(selectedIndex) }
    }

    /// Reads the repeat signs printed in the source. With at least one, the order is rebuilt
    /// from the printed rows and hand-made repeats are dropped; otherwise refresh rests
    /// and timing hints without changing the player's order. Returns the number of repeats.
    func readSigns(using read: ([ScoreSlice], SavedScore) async throws -> [RowSigns]) async throws -> Int {
        try Task.checkCancellation()
        var listed = Set<[ScoreRegion]>()
        let printed = slices.filter { listed.insert($0.regions).inserted }
            .sorted { ($0.page, $0.top) < ($1.page, $1.top) }
        let signs = try await read(printed, original)
        try Task.checkCancellation()
        beginHistoryGroup()
        defer { endHistoryGroup() }
        let repeats = signs.reduce(0) { total, row in
            total + row.signs.count { $0 == .end || $0 == .both } + (row.returnPass == nil ? 0 : 1)
        }
        printedTempo = signs.first?.openingTempo
        printedMeter = signs.first?.printedMeter
        if repeats > 0 {
            slices = PDFLayout.played(printed, signs: signs)
        } else {
            let byRegion = Dictionary(uniqueKeysWithValues: zip(printed.map(\.regions), signs))
            for index in slices.indices {
                let found = byRegion[slices[index].regions]
                slices[index].rests = found?.rests == true ? true : nil
                slices[index].estimatedMeasures = found?.estimatedMeasures
            }
        }
        focus(0)
        return repeats
    }

    func toggleRest() {
        guard let index = selectedIndex else { return }
        beginHistoryGroup()
        defer { endHistoryGroup() }
        slices[index].rests = slices[index].rests == true ? nil : true
    }

    func insertRepeat(from first: Int, through last: Int, after: Int) {
        guard first <= last, [first, last, after].allSatisfy(slices.indices.contains) else { return }
        beginHistoryGroup()
        defer { endHistoryGroup() }
        let copies = slices[first...last].map { $0.duplicate() }
        slices.insert(contentsOf: copies, at: after + 1)
        focus(after + 1)
    }

    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    func select(_ id: ScoreSlice.ID) {
        guard id != selectedID, let index = slices.firstIndex(where: { $0.id == id }) else { return }
        focus(index)
    }

    func range(for boundary: Boundary) -> ClosedRange<Double>? {
        guard let slice = selected else { return nil }
        let low = boundary == .top ? 0 : slice.top + Self.minimumHeight
        let high = boundary == .bottom ? 1 : slice.bottom - Self.minimumHeight
        return low <= high ? low...high : nil
    }

    func value(for boundary: Boundary) -> Double {
        switch boundary {
        case .top: selected?.top ?? 0
        case .cut: cut
        case .bottom: selected?.bottom ?? 1
        }
    }

    func set(_ boundary: Boundary, to value: Double) {
        guard value.isFinite, let index = selectedIndex, let range = range(for: boundary) else { return }
        beginHistoryGroup()
        defer { endHistoryGroup() }
        if boundary == .top && hasSeam(after: index - 1) { moveSeam(after: index - 1, to: value); return }
        if boundary == .bottom && hasSeam(after: index) { moveSeam(after: index, to: value); return }
        let clamped = min(max(value, range.lowerBound), range.upperBound)
        switch boundary {
        case .top: slices[index].top = clamped
        case .cut: cut = clamped
        case .bottom: slices[index].bottom = clamped
        }
        if let inside = self.range(for: .cut) {
            cut = min(max(cut, inside.lowerBound), inside.upperBound)
        }
    }

    var canSplit: Bool { range(for: .cut)?.contains(cut) == true }

    func split() {
        guard canSplit, let index = selectedIndex else { return }
        beginHistoryGroup()
        defer { endHistoryGroup() }
        let slice = slices[index]
        let lower = slice.subrange(cut..<slice.bottom)
        slices[index] = slice.subrange(slice.top..<cut, id: slice.id)
        slices.insert(lower, at: index + 1)
        focus(index + 1)
    }

    func duplicate() {
        guard let index = selectedIndex else { return }
        beginHistoryGroup()
        defer { endHistoryGroup() }
        slices.insert(slices[index].duplicate(), at: index + 1)
        focus(index + 1)
    }

    func canMove(by offset: Int) -> Bool {
        selectedIndex.map { slices.indices.contains($0 + offset) } ?? false
    }

    func move(by offset: Int) {
        guard let index = selectedIndex, slices.indices.contains(index + offset) else { return }
        beginHistoryGroup()
        defer { endHistoryGroup() }
        let destination = index + offset
        slices.insert(slices.remove(at: index), at: destination)
        selectedIndex = destination
    }

    func drop(_ id: UUID, onto target: UUID) -> Bool {
        guard id != target, let start = slices.firstIndex(where: { $0.id == id }),
              let end = slices.firstIndex(where: { $0.id == target }) else { return false }
        beginHistoryGroup()
        defer { endHistoryGroup() }
        select(id)
        move(by: end - start)
        return true
    }

    var canDelete: Bool { slices.count > 1 && selectedIndex != nil }

    func delete() {
        guard canDelete, let index = selectedIndex else { return }
        beginHistoryGroup()
        defer { endHistoryGroup() }
        slices.remove(at: index)
        focus(min(index, slices.count - 1))
    }

    var joinPartner: Int? {
        guard let index = selectedIndex else { return nil }
        return [index + 1, index - 1].first { slices.indices.contains($0) }
    }

    func join(with neighbor: Int? = nil, aspect: (Int) -> Double = { _ in 1 }) {
        guard let index = selectedIndex, let partner = neighbor ?? joinPartner,
              slices.indices.contains(partner), abs(partner - index) == 1 else { return }
        beginHistoryGroup()
        defer { endHistoryGroup() }
        let first = min(index, partner), second = max(index, partner)
        slices[first] = slices[first].joined(with: slices[second], aspect: aspect)
        slices.remove(at: second)
        focus(first)
    }

    func insertPage(_ page: Int) {
        beginHistoryGroup()
        defer { endHistoryGroup() }
        let index = selectedIndex.map { $0 + 1 } ?? slices.endIndex
        slices.insert(ScoreSlice(page: page), at: index)
        focus(index)
    }

    private func focus(_ index: Int) {
        selectedIndex = index
        cut = (slices[index].top + slices[index].bottom) / 2
    }

}
