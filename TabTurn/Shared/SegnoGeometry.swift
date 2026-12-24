import CoreGraphics

/// The Segno sign on a 1024 grid centred on the origin, y pointing down: an S of two circles,
/// a slash through its centre that slices both terminals, and a dot on each side.
/// `Brand/main.swift` draws the icons from it and the splash draws it stroke by stroke.
enum SegnoGeometry {
    static let grid: CGFloat = 1024
    static let letterWidth: CGFloat = 90
    static let slashWidth: CGFloat = 46
    /// Cleared around the slash so it reads as passing over the S at any size.
    static let channelWidth: CGFloat = 106
    static let dotRadius: CGFloat = 44
    static let dotOffset: CGFloat = 250

    /// From the upper terminal to the lower one, the way a pen writes it.
    static var letter: CGPath {
        let radius: CGFloat = 146
        let terminal: CGFloat = 38
        func point(_ centerY: CGFloat, _ degrees: CGFloat) -> CGPoint {
            CGPoint(x: radius * cos(degrees * .pi / 180), y: centerY + radius * sin(degrees * .pi / 180))
        }
        let path = CGMutablePath()
        path.move(to: point(-radius, -terminal))
        for degrees in stride(from: -terminal - 1, through: -270, by: -1) { path.addLine(to: point(-radius, degrees)) }
        for degrees in stride(from: CGFloat(-89), through: 180 - terminal, by: 1) { path.addLine(to: point(radius, degrees)) }
        return path
    }

    /// From lower left to upper right.
    static var slash: CGPath {
        let reach: CGFloat = 392
        let slope: CGFloat = 56 * .pi / 180
        let path = CGMutablePath()
        path.move(to: CGPoint(x: -reach * cos(slope), y: reach * sin(slope)))
        path.addLine(to: CGPoint(x: reach * cos(slope), y: -reach * sin(slope)))
        return path
    }
}
