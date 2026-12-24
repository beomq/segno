import SwiftUI

/// Decoded covers for the scores on screen. It reads the small cover files and never a PDF.
@MainActor @Observable
final class ScoreCovers {
    /// Bumped when a score's cover file is replaced, so its views load the new one.
    private(set) var redrawn: [UUID: Int] = [:]
    @ObservationIgnored private let cache = NSCache<NSUUID, UIImage>()

    init() { cache.totalCostLimit = 24 * 1024 * 1024 }

    func cached(_ id: UUID) -> UIImage? { cache.object(forKey: id as NSUUID) }

    func image(for score: SavedScore) async -> UIImage? {
        if let image = cached(score.id) { return image }
        let path = score.coverURL.path
        let image = await Task.detached(priority: .utility) {
            UIImage(contentsOfFile: path)?.preparingForDisplay()
        }.value
        if let image, let pixels = image.cgImage {
            cache.setObject(image, forKey: score.id as NSUUID, cost: pixels.bytesPerRow * pixels.height)
        }
        return image
    }

    func replaced(_ id: UUID) {
        cache.removeObject(forKey: id as NSUUID)
        redrawn[id, default: 0] += 1
    }

    func forget(_ id: UUID) {
        cache.removeObject(forKey: id as NSUUID)
        redrawn[id] = nil
    }
}

struct ScoreCoverView: View {
    let score: SavedScore
    let covers: ScoreCovers
    var radius: CGFloat = 12
    @State private var loaded: UIImage?
    @State private var missing = false

    var body: some View {
        let image = loaded ?? covers.cached(score.id)
        Color.segnoCream
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if missing {
                    // Scores saved before covers existed get theirs the first time they are opened.
                    Image("SegnoGlyph").resizable().scaledToFit().padding(radius * 1.6)
                        .foregroundStyle(Color.segnoInk.opacity(0.22))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color(uiColor: .separator), lineWidth: 0.5)
            }
            .task(id: covers.redrawn[score.id]) {
                loaded = await covers.image(for: score)
                missing = loaded == nil
            }
            .accessibilityHidden(true)
    }
}
