import Foundation

struct SavedScore: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var title: String
    var slices: [ScoreSlice]
    var arrangement: Song?
    var paper: [PageGeometry]?
    /// Source rows in playing order, one visit per entry; repeats are copies with new IDs.
    /// Nil keeps only the card layout in `slices`, which a conversion never rewrites.
    var rowSlices: [ScoreSlice]? = nil
    /// Only present for a clear tempo and matching quarter-note meter in the text layer.
    var printedTempo: PrintedTempo?
    var printedMeter: ScoreMeter?
    /// Copies keep an independent take even when they share every PDF byte.
    var syncVariant: UUID?
    /// nil denotes an older import whose local edits cannot safely be inferred.
    var hasEditedOrder: Bool?

    // Missing on imports made before the full-resolution system pass. Never
    // rewrite those visits on open: they may carry edits or a recorded take.
    static let currentLineScan = 2
    var lineScanVersion: Int?
    var canRescanCopy: Bool {
        arrangement == nil && rowSlices != nil && (lineScanVersion ?? 1) < Self.currentLineScan
    }

    /// Set for a score read from a tab file. Its rows are the bars in playing order.
    var tab: TabPart?

    init(id: UUID = UUID(), title: String, slices: [ScoreSlice]) {
        self.id = id
        self.title = title
        self.slices = slices
    }
}
