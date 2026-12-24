import Foundation

extension PageScan {
    /// Refine only fresh, printed pages. A thumbnail finds lyric-only strips
    /// and margins well, but pale artwork can fill an entire gap at that scale.
    /// The repeat scan already knows the full-resolution staves and the vertical
    /// connectors that keep piano hands or notation plus TAB on a single line.
    func systemBreaks(_ suggested: [Double]) -> [Double] {
        guard !systems.isEmpty else { return suggested }
        let scale = Double(height)
        let bounds = systems.compactMap { group -> ClosedRange<Int>? in
            guard let first = group.first, let last = group.last else { return nil }
            return first.top...last.bottom
        }
        var cuts = suggested.filter { cut in
            let y = Int(cut * scale)
            return !bounds.contains { $0.contains(y) }
        }
        // One system near the top and a short block of credits at the
        // bottom must not create a turn through half a page of white space.
        if let last = systems.last?.last {
            let footer = height * 9 / 10
            let noise = Self.width / 200
            // Locate the actual end of the notes and lyrics. Deep ledger
            // lines can extend well below the last staff.
            if let bodyEnd = darkPixelsPerRow[..<footer].lastIndex(where: { $0 > noise }),
               footer - max(bodyEnd, last.bottom) >= height / 2,
               darkPixelsPerRow[footer...].contains(where: { $0 > noise }) {
                cuts.removeAll { Int($0 * scale) > max(last.bottom, bodyEnd - last.spacing) }
            }
        }
        let soloRun = systems.count >= 3 && systems.allSatisfy { $0.count == 1 }
        for (above, below) in zip(systems, systems.dropFirst()) {
            guard let upper = above.last, let lower = below.first else { continue }
            let gap = (upper.bottom + 1)..<lower.top
            let space = min(upper.spacing, lower.spacing)
            guard gap.count >= 3 * space else { continue }
            // In a run of widely spaced solo parts a beam can hide an
            // outer rule. Don't apply that exception to paired staves.
            let allowMissingRule = soloRun && gap.count >= 7 * max(upper.spacing, lower.spacing)
            guard matchingPart(above, below, allowMissingRule: allowMissingRule) else { continue }
            let existing = cuts.indices.filter { gap.contains(Int(cuts[$0] * scale)) }
            // Several breaks may deliberately enclose a lyric-only strip.
            guard existing.count < 2 else { continue }
            func clearance(_ y: Int) -> Int { min(y - upper.bottom, lower.top - y) }
            if let index = existing.first {
                // A pale watermark may begin below the lyrics or end above
                // the chords, leaving the only apparent gap against a staff.
                let old = Int(cuts[index] * scale)
                guard clearance(old) < space * 3,
                      let y = quietBand(in: gap, space: space),
                      clearance(y) >= clearance(old) + space else { continue }
                cuts[index] = Double(y) / scale
            } else if let y = quietBand(in: gap, space: space) {
                cuts.append(Double(y) / scale)
            }
        }
        return cuts.sorted()
    }

    /// A voice may drop out for a TAB-only passage. The shared part can
    /// occur anywhere within either group of vertically connected staves.
    private func matchingPart(_ above: [Staff], _ below: [Staff], allowMissingRule: Bool) -> Bool {
        above.contains { a in
            below.contains { b in
                (4...6).contains(a.lines.count) && (4...6).contains(b.lines.count) &&
                abs(a.lines.count - b.lines.count) <= (allowMissingRule ? 1 : 0) &&
                min(a.spacing, b.spacing) * 3 >= max(a.spacing, b.spacing) * 2
            }
        }
    }

    /// Prefer the widest empty band, then the one nearest the middle of the
    /// gap. A few narrow stems may cross it, but dense text is never a cut.
    private func quietBand(in gap: Range<Int>, space: Int) -> Int? {
        let middle = (gap.lowerBound + gap.upperBound) / 2
        // Relax the ink ceiling only for well separated systems. A few
        // fingerings can leave a very short trough even in a large gap.
        let sparseLimit = Self.width / 40
        for limit in [0, Self.width / 200, sparseLimit] {
            let sparse = limit == sparseLimit
            if sparse && gap.count < 6 * space { return nil }
            let minimum = max(3, space / (sparse ? 5 : 3))
            var start = gap.lowerBound
            var best: (y: Int, width: Int)?
            for y in gap.lowerBound...gap.upperBound {
                guard y == gap.upperBound || darkPixelsPerRow[y] > limit else { continue }
                let width = y - start
                let center = (start + y) / 2
                start = y + 1
                guard width >= minimum else { continue }
                if let best, best.width > width ||
                    (best.width == width && abs(best.y - middle) <= abs(center - middle)) { continue }
                best = (center, width)
            }
            if let best { return best.y }
        }
        return nil
    }
}
