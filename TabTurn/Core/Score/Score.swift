import CoreGraphics
import Foundation

struct Staff {
    let sourcePage: Int
    let bars: ClosedRange<Int>
    // Vertical limits from the top of the original page, normalized to a width of 1000.
    let y: ClosedRange<CGFloat>
    /// The bass has nothing to play: the publisher prints only the melody, or only rests.
    let rests: Bool

    // A beam extends below the next chord's top edge in two places. These are
    // complementary cuts in the same 1000-wide source coordinates as the rows.
    var sharedEdge: CGRect? {
        switch bars.lowerBound {
        case 22, 26: CGRect(x: 915.8, y: 308, width: 27, height: 10)
        case 58, 62: CGRect(x: 479, y: 305, width: 30, height: 6)
        default: nil
        }
    }

    init(_ page: Int, _ bars: ClosedRange<Int>, _ y: ClosedRange<CGFloat>, rests: Bool = false) {
        self.sourcePage = page
        self.bars = bars
        self.y = y
        self.rests = rests
    }
}

enum Song: String, CaseIterable, Codable, Sendable {
    case horizon = "수평선"
    case start = "시작"

    static func recognize(digest: String) -> Song? {
        switch digest {
        case "30d91f26a7b7c867cfa4b8d2c316d246a395d9b09d3145f3711334c2fa9dc0a7": return .horizon
        case "3e6c5f2a89a7f269db04ed22f76c8fdaa29454df93c91827036e8b29e64cde71": return .start
        default: return nil
        }
    }

    var artist: String {
        switch self {
        case .horizon: "back number"
        case .start: "가호"
        }
    }

    var lines: [Staff] {
        switch self {
        case .horizon:
            // 45 closes the repeat. On the second pass take ending 2 at 46 instead of 30.
            var lines = Self.horizonLines
            lines.insert(contentsOf: Self.horizonLines[5...6], at: 11)
            return lines
        case .start: return Self.startLines
        }
    }

    private static let horizonLines: [Staff] = [
        Staff(1, 1...4, 218...527),
        Staff(1, 5...9, 532...805),
        Staff(1, 10...13, 830...939, rests: true),
        Staff(1, 14...17, 950...1060, rests: true),
        Staff(1, 18...21, 1071...1344),
        Staff(2, 22...25, 44...318),
        Staff(2, 26...29, 308...573),
        Staff(2, 30...33, 573...837),
        Staff(2, 34...37, 838...1098),
        Staff(2, 38...41, 1099...1360),
        Staff(3, 42...45, 44...315),
        Staff(3, 46...48, 340...617),
        Staff(3, 49...51, 641...915),
        Staff(3, 52...54, 951...1063, rests: true),
        Staff(3, 55...57, 1090...1360),
        Staff(4, 58...61, 44...311),
        Staff(4, 62...65, 305...565),
        Staff(4, 66...69, 566...830),
        Staff(4, 70...73, 831...1093),
        Staff(4, 74...76, 1094...1360)
    ]

    private static let startLines: [Staff] = [
        Staff(1, 1...4, 231...452),
        Staff(1, 5...8, 472...673),
        Staff(1, 9...12, 693...870),
        Staff(1, 13...16, 888...1086),
        Staff(1, 17...20, 1100...1282),
        Staff(2, 21...24, 32...230),
        Staff(2, 25...28, 253...429),
        Staff(2, 29...32, 448...648),
        Staff(2, 33...36, 667...846),
        Staff(2, 37...40, 864...1066),
        Staff(2, 41...44, 1080...1259),
        Staff(3, 45...48, 32...230),
        Staff(3, 49...52, 253...429),
        Staff(3, 53...56, 448...642),
        Staff(3, 57...60, 666...840),
        Staff(3, 61...64, 857...1048, rests: true),
        Staff(3, 65...69, 1068...1242),
        Staff(4, 70...73, 32...230),
        Staff(4, 74...77, 253...429),
        Staff(4, 78...81, 448...642),
        Staff(4, 82...86, 666...840)
    ]
}
