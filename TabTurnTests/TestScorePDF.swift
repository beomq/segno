import UIKit
import XCTest
@testable import TabTurn

/// Identical bytes across independent imports. Uneven marks distinguish cropped regions.
enum TestScorePDF {
    static let data = draw(offset: 0)
    static let other = draw(offset: 140)

    private static func draw(offset: Int) -> Data {
        UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 600)).pdfData { context in
            for page in 1...4 {
                context.beginPage()
                for row in 0..<3 {
                    let top = 80 + row * 180
                    for line in 0..<5 {
                        context.cgContext.fill(CGRect(x: 20, y: top + line * 7, width: 360, height: 1))
                    }
                    context.cgContext.fill(CGRect(x: 380, y: top, width: 1, height: 29))
                    context.cgContext.fill(CGRect(x: 40 + offset + page * 10, y: top + 10, width: 8 + row * 10, height: 5))
                }
            }
        }
    }

    static func document(_ data: Data = TestScorePDF.data) throws -> CGPDFDocument {
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        return try XCTUnwrap(CGPDFDocument(provider))
    }
}

extension XCTestCase {
    func scorePDF(_ data: Data = TestScorePDF.data) throws -> URL {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".pdf")
        try data.write(to: url)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    /// Exercise an existing fixed arrangement without pretending the generated PDF was recognized.
    @MainActor func arrangedScore(_ arrangement: Song, pdf: Data = TestScorePDF.data) async throws -> SavedScore {
        var score = try await ScoreLibrary.shared.importPDF(from: scorePDF(pdf))
        let imported = score
        addTeardownBlock { try await ScoreLibrary.shared.remove(imported) }
        score.arrangement = arrangement
        score.rowSlices = nil
        try await ScoreLibrary.shared.save(score)
        return score
    }
}
