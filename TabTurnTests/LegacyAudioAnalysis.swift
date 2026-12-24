// Builds realistic v9 timing records for regression tests. Not part of Segno.
import Foundation
import Accelerate
import AVFAudio
@testable import TabTurn

/// A short-time spectral change signal, one point per ~10 ms. PCM stays in the
/// decoder and a rolling analysis window. Only the chosen row times are saved.
struct AudioPulse {
    let novelty: [Double]
    let step: Double
    let origin: Double
    var power: [Float] = []

    /// A weak fallback when beat alignment is unavailable. Only locate an audible
    /// beginning, never infer a tempo or create turns from volume alone.
    @concurrent static func firstSound(in url: URL) async throws -> Double? {
        guard url.isFileURL else { return nil }
        try Task.checkCancellation()
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = file.processingFormat
        let rate = format.sampleRate
        guard (8000...192000).contains(rate), (1...8).contains(format.channelCount) else { return nil }
        let hop = Int((rate / 100).rounded())
        let capacity = AVAudioFrameCount(hop * 25)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity),
              let input = buffer.floatChannelData else { return nil }
        var levels: [(frames: Int, rms: Float)] = []
        // Bound the extra decode to the opening 20 seconds, including for long files.
        // Some decoders return a short buffer well before EOF. Count real samples,
        // including a fractional window at the end of each such buffer.
        let limit = min(Int(file.length), Int(rate * 20))
        var decoded = 0
        while decoded < limit {
            try Task.checkCancellation()
            let requested = min(Int(capacity), limit - decoded)
            try file.read(into: buffer, frameCount: AVAudioFrameCount(requested))
            let frames = Int(buffer.frameLength)
            guard frames > 0 else { break }
            decoded += frames
            for offset in stride(from: 0, to: frames, by: hop) {
                let count = min(hop, frames - offset)
                var level: Float = 0
                for channel in 0..<Int(format.channelCount) {
                    var rms: Float = 0
                    vDSP_rmsqv(input[channel] + offset, 1, &rms, vDSP_Length(count))
                    guard rms.isFinite else { return nil }
                    level = max(level, rms)
                }
                levels.append((count, level))
            }
        }
        // Ignore isolated clicks and near-silence. Keep antiphase stereo audible.
        let threshold = max(0.0005, (levels.map(\.rms).max() ?? 0) * 0.015)
        var position = 0, run = 0
        for (count, rms) in levels {
            position += count
            run = rms >= threshold ? run + count : 0
            if run >= 5 * hop { return Double(position - run) / rate }
        }
        return nil
    }

    static func read(file url: URL) throws -> AudioPulse {
        guard url.isFileURL else { throw AudioMatchError.unreadable }
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = file.processingFormat
        let rate = format.sampleRate
        let length = file.length
        guard (8000...192000).contains(rate), (1...8).contains(format.channelCount), length > 0
        else { throw AudioMatchError.unreadable }
        let duration = Double(length) / rate
        guard duration <= 1200 else { throw AudioMatchError.tooLong }
        guard duration >= 4 else { throw AudioMatchError.uncertain }

        let hop = Int((rate / 100).rounded())
        let exponent = vDSP_Length(ceil(log2(rate * 0.032)))
        let size = 1 << Int(exponent)
        let half = size / 2
        let capacity = AVAudioFrameCount(hop * 50)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity),
              let input = buffer.floatChannelData,
              let fft = vDSP_create_fftsetup(exponent, FFTRadix(kFFTRadix2)) else { throw AudioMatchError.unreadable }
        defer { vDSP_destroy_fftsetup(fft) }

        let channels = Int(format.channelCount)
        let edges = [35, 90, 150, 240, 380, 600, 900, 1350, 2000, 3000, 4500, 6500, 9500, 14000]
            .map { min(half, max(1, Int((Double($0 * size) / rate).rounded()))) }
        let bands = zip(edges, edges.dropFirst()).compactMap { a, b in a < b ? a..<b : nil }
        var previous = [Double](repeating: 0, count: bands.count)
        var signal = [Double]()
        signal.reserveCapacity(Int(duration * 101))
        var powers = [Float]()
        powers.reserveCapacity(signal.capacity)
        let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
        var rolling = Array(repeating: [Float](repeating: 0, count: size + Int(capacity)), count: channels)
        var samples = [Float](repeating: 0, count: size)
        var real = [Float](repeating: 0, count: half)
        var imag = real
        var power = real
        var combined = real
        var peak: Float = 0
        var history = size - hop
        // Some compressed decoders raise an Objective-C exception when queried
        // for framePosition. Decode sequentially and count actual PCM frames.
        var decoded: AVAudioFramePosition = 0
        while decoded < length {
            try Task.checkCancellation()
            try file.read(into: buffer, frameCount: capacity)
            let frames = Int(buffer.frameLength)
            guard frames > 0 else { break }
            decoded += AVAudioFramePosition(frames)
            for c in 0..<channels {
                var maximum: Float = 0
                vDSP_maxmgv(input[c], 1, &maximum, vDSP_Length(frames))
                guard maximum.isFinite else { throw AudioMatchError.unreadable }
                peak = max(peak, maximum)
                rolling[c].withUnsafeMutableBufferPointer { dest in
                    dest.baseAddress!.advanced(by: history).update(from: input[c], count: frames)
                }
            }
            var cursor = 0
            while cursor + size <= history + frames {
                for c in 0..<channels {
                    // Sum per-channel power. Opposite-polarity stereo must not cancel.
                    rolling[c].withUnsafeBufferPointer { pcm in
                        vDSP_vmul(pcm.baseAddress! + cursor, 1, window, 1, &samples, 1, vDSP_Length(size))
                    }
                    real.withUnsafeMutableBufferPointer { re in
                        imag.withUnsafeMutableBufferPointer { im in
                            var bins = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                            samples.withUnsafeBytes { raw in
                                vDSP_ctoz(raw.bindMemory(to: DSPComplex.self).baseAddress!, 2, &bins, 1, vDSP_Length(half))
                            }
                            vDSP_fft_zrip(fft, &bins, 1, exponent, FFTDirection(FFT_FORWARD))
                            vDSP_zvmags(&bins, 1, &power, 1, vDSP_Length(half))
                        }
                    }
                    combined.withUnsafeMutableBufferPointer { dst in
                        if c == 0 {
                            power.withUnsafeBufferPointer { dst.baseAddress!.update(from: $0.baseAddress!, count: half) }
                        } else {
                            vDSP_vadd(dst.baseAddress!, 1, power, 1, dst.baseAddress!, 1, vDSP_Length(half))
                        }
                    }
                }
                var increase = 0.0
                var total: Float = 0
                combined.withUnsafeBufferPointer { spectrum in
                    for (i, range) in bands.enumerated() {
                        var sum: Float = 0
                        vDSP_sve(spectrum.baseAddress! + range.lowerBound, 1, &sum, vDSP_Length(range.count))
                        total += sum
                        let level = log1p(80 * sqrt(Double(sum) / Double(channels)) / Double(size))
                        increase += max(0, level - previous[i])
                        previous[i] = level
                    }
                }
                guard increase.isFinite else { throw AudioMatchError.unreadable }
                signal.append(increase)
                powers.append(total)
                cursor += hop
            }
            history += frames - cursor
            for c in 0..<channels {
                rolling[c].withUnsafeMutableBufferPointer { block in
                    let p = block.baseAddress!
                    memmove(p, p + cursor, history * MemoryLayout<Float>.stride)
                }
            }
        }
        guard peak > 0.0005, signal.count >= 300, let high = powers.max(), high > 0
        else { throw AudioMatchError.uncertain }
        // Low-bit-depth sustained tones have periodic quantization noise. Reject
        // them before normalizing novelty, even with silence at either end.
        let active = powers.filter { $0 > high * 0.0001 }.sorted()
        guard active.count >= 20, active[active.count * 9 / 10] > active[active.count / 10] * 1.25
        else { throw AudioMatchError.uncertain }
        return AudioPulse(novelty: signal, step: Double(hop) / rate,
                          origin: Double(hop - half) / rate, power: powers)
    }
}

extension AudioMatch {
    struct Map {
        let boundaries: [Int]
        let printedBPM: Int?
        var beatsPerMeasure: Int?
        var count: Int { boundaries.last ?? 0 }
    }

    /// Spectral novelty, autocorrelation and a beat-spacing penalty follow Ellis (2007).
    /// The score constrains the number of pulses. File duration alone never creates a guide.
    static func estimate(_ pulse: AudioPulse, maps: [Map]) throws -> (Double, AudioMatch) {
        let signal = pulse.novelty
        guard signal.count >= 300, pulse.step.isFinite, (0.009...0.011).contains(pulse.step),
              let peak = signal.max(), peak > 0.01 else { throw AudioMatchError.uncertain }
        var prefix = [0.0]
        for value in signal { prefix.append(prefix[prefix.count - 1] + value) }
        var accents = [Double](repeating: 0, count: signal.count)
        for i in 2..<(signal.count - 2) {
            let lo = max(0, i - 11), hi = min(signal.count, i + 12)
            let mean = (prefix[hi] - prefix[lo]) / Double(hi - lo)
            let smooth = (prefix[i + 3] - prefix[i - 2]) / 5
            accents[i] = max(0, smooth - 1.18 * mean)
        }
        let peaks = (1..<(accents.count - 1)).filter {
            accents[$0] > accents[$0 - 1] && accents[$0] >= accents[$0 + 1] && accents[$0] > peak * 0.005
        }
        guard peaks.count >= 8 else { throw AudioMatchError.uncertain }
        let sorted = peaks.map { accents[$0] }.sorted()
        let scale = sorted[Int(Double(sorted.count - 1) * 0.90)]
        guard scale > 0 else { throw AudioMatchError.uncertain }
        for i in accents.indices { accents[i] = min(1.4, accents[i] / scale) }
        let events = peaks.filter { accents[$0] >= 0.23 }
        guard let first = events.first, let last = events.last, last - first > 300
        else { throw AudioMatchError.uncertain }

        // Correlation supplies independent rhythmic evidence and distinguishes
        // a beat from half/double tempo. Penalize unsupported score lengths.
        let minLag = Int((60 / (240 * pulse.step)).rounded())
        let maxLag = Int((60 / (30 * pulse.step)).rounded())
        var correlation = [Double](repeating: 0, count: maxLag * 2 + 3)
        accents.withUnsafeBufferPointer { points in
            let p = points.baseAddress!
            var energy = 0.0
            vDSP_dotprD(p, 1, p, 1, &energy, vDSP_Length(points.count))
            for lag in minLag...min(correlation.count - 1, points.count / 2) {
                var product = 0.0
                vDSP_dotprD(p, 1, p + lag, 1, &product, vDSP_Length(points.count - lag))
                correlation[lag] = product / max(energy, 1e-10)
            }
        }
        var best: (score: Double, start: Double, match: AudioMatch, step: Double, steady: Bool)?
        for map in maps {
            try Task.checkCancellation()
            guard map.count >= 12, map.count <= 4800, events.count * 3 >= map.count,
                  map.boundaries.first == 0, map.boundaries.count >= 3 else { continue }
            let span = Double(last - first)
            let period = span / Double(map.count - 1)
            guard period >= Double(minLag) * 0.94, period <= Double(maxLag) * 1.06 else { continue }
            if let bpm = map.printedBPM, abs(60 / (pulse.step * period) / Double(bpm) - 1) > 0.24 { continue }
            let lo = max(minLag, Int(period * 0.88)), hi = min(maxLag, Int(ceil(period * 1.12)))
            guard lo <= hi else { continue }
            func strength(_ lag: Int) -> Double {
                let doubled = max(correlation[lag * 2], correlation[lag * 2 - 1], correlation[lag * 2 + 1])
                return correlation[lag] * 0.68 + doubled * 0.32
            }
            guard let lag = (lo...hi).max(by: { strength($0) < strength($1) }),
                  strength(lag) >= 0.12 else { continue }
            // A soft downbeat can precede the first loud snare. Only recover it
            // when a peak is one rhythmic period earlier, not on arbitrary noise.
            let origin = peaks.last { i in
                i < first && accents[i] >= 0.12 &&
                abs(Double(first - i) / Double(lag) - 1) < 0.1
            } ?? first
            let corrected = Double(last - origin) / Double(map.count - 1)
            let target = Double(lag) * 0.7 + corrected * 0.3
            var path = try trace(accents, first: origin, last: last, target: target)
            let extra = path.count - map.count
            let meter = map.beatsPerMeasure ?? 4
            if (extra == meter || extra == 2 * meter), (2...4).contains(meter),
               isCountIn(extra, beats: path, lag: lag, power: pulse.power, accents: accents) {
                path.removeFirst(extra)
            }
            // Some recordings begin with a weak upbeat, then a clear second beat.
            // Recover a missing downbeat only when both the count and phase agree.
            if path.count == map.count - 1, abs(origin - lag) < max(3, lag / 9),
               peaks.contains(where: { i in i < origin && accents[i] > 0.10 &&
                   abs(Double(origin - i) / Double(lag) - 0.5) < 0.1 }) {
                path.insert(max(0, origin - lag), at: 0)
            }
            // A syncopated guitar can pull the local path onto an eighth-note
            // offbeat. A steady grid needs independent support throughout the take.
            let steady = try steadyBeats(pulse, events: events, accents: accents, start: path.first ?? origin,
                                         lag: lag, map: map)
            if let steady { path = steady }
            guard abs(path.count - map.count) <= 1, let startFrame = path.first,
                  let lastFrame = path.last, lastFrame > startFrame else { continue }
            let hits = path.filter { accents[$0] > 0.20 }
            // Alternate pulses and triplets in 4/4 can resemble an unmarked
            // 2/4 or 3/4 chart. Require a stable phase for these alternatives.
            // A signature actually read from the score still allows tempo drift.
            if maps.count > 1 && map.beatsPerMeasure != 4 {
                guard steady != nil, (signal.count - lastFrame) * 2 >= lag else { continue }
            }
            if steady == nil {
                guard strength(lag) >= 0.16, hits.count * 2 >= path.count else { continue }
                // A missing beat plus a late first attack is ambiguous. An
                // instrumental rest at the start would shift every single row.
                if path.count < map.count, startFrame >= lag / 2,
                   signal.count - lastFrame < lag * 3 / 2 { continue }
            }
            let step = Double(lastFrame - startFrame) / Double(path.count - 1)
            let bpm = Int((60 / (step * pulse.step)).rounded())
            let start = max(0, pulse.origin + Double(startFrame) * pulse.step)
            let offsets = map.boundaries.map { beat in
                let frame = beat < path.count ? Double(path[beat]) :
                    Double(lastFrame) + Double(beat - path.count + 1) * step
                return (frame - Double(startFrame)) * pulse.step
            }
            let match = AudioMatch(offsets: offsets, bpm: bpm, beatsPerMeasure: map.beatsPerMeasure)
            guard match.fits(map.boundaries.count - 1), let finalRow = offsets.dropLast().last,
                  start + finalRow < Double(signal.count) * pulse.step else { continue }
            let support = Double(hits.count) / Double(path.count)
            // Half-tempo often has the strongest snare correlation. Prefer a
            // stable pulse train and, only as a prior for unmarked charts, 4/4.
            let deviation = zip(path, path.dropFirst()).reduce(0.0) {
                $0 + abs(Double($1.1 - $1.0) / Double(lag) - 1)
            } / Double(path.count - 1)
            // A snare on two and four can be louder than every kick. When both
            // pulse levels explain the whole chart, prefer the denser stable one.
            let prior = map.beatsPerMeasure == 4 && deviation <= 0.08 ? 0.45 : 0
            let quality = strength(lag) + 0.35 * support + prior - 2.5 * deviation
                - 0.035 * Double(abs(path.count - map.count))
            if quality > (best?.score ?? -.infinity) { best = (quality, start, match, step, steady != nil) }
        }
        guard let best else { throw AudioMatchError.uncertain }
        // A missing repeat can give a plausible beat count at a different tempo.
        // Reject the best interpretation when the audio contradicts its ending
        // or bar period. Falling through to a weaker meter can hide the same error.
        if let end = best.match.offsets.last {
            let frame = (best.start + end - pulse.origin) / pulse.step
            if pulse.power.count == signal.count, let high = pulse.power.max(), high > 0,
               let lastSound = pulse.power.lastIndex(where: { $0 > high * 0.0004 }),
               Double(lastSound) > frame + 1.5 * best.step { throw AudioMatchError.uncertain }
            // A fixed autocorrelation lag is only meaningful at a steady tempo.
            if best.steady, let meter = best.match.beatsPerMeasure,
               conflictingBars(accents, length: best.step * Double(meter)) { throw AudioMatchError.uncertain }
        }
        return (best.start, best.match)
    }

    /// A repeating two-bar phrase may have very different adjacent bars. Only
    /// abstain when a competing grouping fits better than both one and two bars.
    private static func conflictingBars(_ signal: [Double], length: Double) -> Bool {
        let count = signal.count
        guard length >= 6, length * 4 + 4 < Double(count) else { return false }
        return signal.withUnsafeBufferPointer { points in
            let p = points.baseAddress!
            var energy = 0.0
            vDSP_dotprD(p, 1, p, 1, &energy, vDSP_Length(count))
            guard energy > 0 else { return false }
            func recurrence(_ factor: Double) -> Double {
                let lag = Int((length * factor).rounded())
                var peak = 0.0
                for shift in (lag - 2)...(lag + 2) {
                    var sum = 0.0
                    vDSP_dotprD(p, 1, p + shift, 1, &sum, vDSP_Length(count - shift))
                    peak = max(peak, sum * Double(count) / (energy * Double(count - shift)))
                }
                return peak
            }
            let expected = max(recurrence(1), recurrence(2))
            let threshold = max(expected * 1.35, expected + 0.08)
            return [2.0 / 3, 3.0 / 4, 4.0 / 3, 3.0 / 2].contains { recurrence($0) > threshold }
        }
    }

    /// Check a metronomic interpretation against the attacks, including those
    /// between beats. Duration proposes a period but never proves it. When the
    /// tempo drifts, retain the dynamic path instead of forcing a uniform pace.
    private static func steadyBeats(_ pulse: AudioPulse, events: [Int], accents: [Double],
                                    start: Int, lag: Int, map: Map) throws -> [Int]? {
        guard map.count >= 24, let last = events.last else { return nil }
        let zero = max(0, Int((-pulse.origin / pulse.step).rounded()))
        let end = Double(accents.count + zero)
        let beats = Double(map.count)
        let measured = 60 / (pulse.step * Double(lag))
        let bpms = (Int(measured.rounded()) - 2)...(Int(measured.rounded()) + 2)
        var spans = bpms.map { 60 / (Double($0) * pulse.step) }
        if let printed = map.printedBPM { spans.append(60 / (Double(printed) * pulse.step)) }
        spans.append((end - Double(start)) / beats)
        var trials = spans.map { (start, $0) }
        // Permit up to two quiet beats only for an otherwise complete take.
        if start - zero <= 2 * lag + lag / 6 {
            // Break a tie in favour of the full final beat. A path that starts
            // on beat two can otherwise put its last beat exactly at the cut.
            trials.insert((zero, Double(accents.count) / beats), at: 0)
        }
        var best: (Int, Double, Double)?
        for (first, span) in trials {
            try Task.checkCancellation()
            guard abs(span - Double(lag)) <= max(1.6, 0.025 * span),
                  Double(first) + (beats - 1) * span < Double(accents.count - 1),
                  (beats - 4...beats + 0.08).contains(Double(last - first) / span) else { continue }
            // Require the same subdivision in every quarter of the recording.
            // Keep the tolerance proportional so a denser grid is no easier to fit.
            for division in [2.0, 3.0, 4.0] {
                var mass = [Double](repeating: 0, count: 4)
                var aligned = mass
                var attacks = Set<Int>()
                for event in events where event >= first - 3 {
                    let beat = Double(event - first) / span
                    let index = min(3, max(0, Int(4 * beat / beats)))
                    let weight = accents[event]
                    mass[index] += weight
                    let subdivision = beat * division
                    let nearest = subdivision.rounded()
                    if abs(subdivision - nearest) < 0.20 {
                        aligned[index] += weight
                        attacks.insert(Int(nearest))
                    }
                }
                guard attacks.count >= max(16, map.count / 3),
                      zip(aligned, mass).allSatisfy({ $1 > 0 && $0 >= 0.5 * $1 }) else { continue }
                let support = aligned.reduce(0, +) / mass.reduce(0, +)
                guard support >= 2.0 / 3, support > (best?.2 ?? 0) else { continue }
                best = (first, span, support)
            }
        }
        guard let (first, span, _) = best else { return nil }
        return (0..<map.count).map { first + Int((Double($0) * span).rounded()) }
    }

    /// A longer edit is not a count-in. Require one or two full bars of regular
    /// isolated clicks, followed by music with audible energy between attacks.
    private static func isCountIn(_ count: Int, beats: [Int], lag: Int, power: [Float],
                                  accents: [Double]) -> Bool {
        guard power.count == accents.count, beats.count > count + 4 else { return false }
        var filled = 0
        for i in 0..<(count + 4) {
            let start = beats[i], length = beats[i + 1] - start
            let hit = power[max(0, start - 2)..<(start + length / 4)].max() ?? 0
            let body = power[(start + length / 4)..<(start + length * 4 / 5)].max() ?? 0
            if i < count {
                guard abs(length - lag) <= max(2, lag / 12), accents[start] > 0.20,
                      hit > 0, body < hit * 0.002 else { return false }
            } else if body > hit * 0.016, body > 0 {
                filled += 1
            }
        }
        return filled >= 3
    }

    /// Find actual beats across the recording instead of extrapolating the first bar.
    /// Evaluate each candidate once and retain just its best predecessor.
    private static func trace(_ signal: [Double], first: Int, last: Int, target: Double) throws -> [Int] {
        let lo = Int((target * 0.82).rounded()), hi = Int((target * 1.18).rounded())
        guard lo > 0, last - first >= hi else { return [] }
        let cost = (lo...hi).map { 28 * pow(log(Double($0) / target), 2) }
        var best = [Double](repeating: -.infinity, count: last + 1)
        var parent = [Int](repeating: -1, count: last + 1)
        best[first] = signal[first]
        for i in (first + lo)...last {
            if i.isMultiple(of: 1024) { try Task.checkCancellation() }
            var score = -Double.infinity
            var previous = -1
            for spacing in lo...min(i - first, hi) {
                let value = best[i - spacing] - cost[spacing - lo]
                if value > score { score = value; previous = i - spacing }
            }
            best[i] = score + signal[i]
            parent[i] = previous
        }
        guard var index = (max(first, last - Int(target * 0.85))...last).max(by: { best[$0] < best[$1] })
        else { return [] }
        var path = [Int]()
        while index >= first {
            path.append(index)
            index = parent[index]
        }
        return path.reversed()
    }
}

extension AudioMatch {
    /// Only the local, sandboxed MR copy is an input. The embedded video player
    /// neither exposes nor supplies PCM. Never analyze a remote URL or a microphone.
    @concurrent static func analyze(_ track: BackingTrack, for score: SavedScore) async throws -> RowTiming {
        try Task.checkCancellation()
        guard let file = track.audioURL(in: score.url.deletingLastPathComponent()) else { throw AudioMatchError.unreadable }
        if score.arrangement == nil, score.printedMeter == .unsupported { throw AudioMatchError.meter }
        let maps = candidates(for: score)
        guard !maps.isEmpty else {
            throw AutomaticTiming.measures(in: score) == nil ? AudioMatchError.bars : AudioMatchError.uncertain
        }
        let pulse: AudioPulse
        do { pulse = try AudioPulse.read(file: file) }
        catch is CancellationError { throw CancellationError() }
        catch let error as AudioMatchError { throw error }
        catch { throw AudioMatchError.unreadable }
        let (start, match) = try estimate(pulse, maps: maps)
        try Task.checkCancellation()
        var timing = RowTiming(score: score)
        try timing.enable(.audio(match), from: start, score: score)
        return timing
    }

    static func candidates(for score: SavedScore) -> [Map] {
        if let song = score.arrangement {
            let map = BeatMap(song: song)
            return [Map(boundaries: map.starts + [map.end], printedBPM: song.printedBPM)]
        }
        guard let measures = AutomaticTiming.measures(in: score), measures.count > 1 else { return [] }
        guard score.printedMeter != .unsupported, score.printedTempo?.isValid != false else { return [] }
        let meters = (score.printedTempo?.beatsPerMeasure ?? score.printedMeter?.beats).map { [$0] } ?? [4, 3, 2]
        return meters.map { meter in
            var boundaries = [0]
            for bars in measures { boundaries.append((boundaries.last ?? 0) + bars * meter) }
            return Map(boundaries: boundaries, printedBPM: score.printedTempo?.bpm, beatsPerMeasure: meter)
        }.filter { (12...4800).contains($0.count) }
    }
}

extension SavedScore {
    /// Reproduce the previous version's import for compatibility tests.
    func historicMR(_ url: URL) async throws -> BackingTrack {
        let store = BackingStore(score: self)
        var track = try await store.importAudio(url)
        track.method = nil
        do {
            track.rowTiming = try await AudioMatch.analyze(track, for: self)
            track.detectedStart = track.rowTiming?.guide?.start
        } catch is CancellationError { throw CancellationError() }
        catch {
            track.audioMatchIssue = error as? AudioMatchError ?? .uncertain
            if let file = track.audioURL(in: store.folder) {
                track.detectedStart = try? await AudioPulse.firstSound(in: file)
            }
        }
        return track
    }
}

// Reproduce old setup actions solely to exercise pre-v10 records.
extension TimingSetup {
    func canUseMR(_ source: BackingTrack, for target: BackingTrack) -> Bool {
        guard target.videoID != nil, source.videoID == nil, !source.usesLegacyTiming,
              let timing = source.rowTiming, timing.matches(score), timing.times.isEmpty,
              case .audio = timing.guide?.basis else { return false }
        return !target.usesLegacyTiming && target.matches(score)
    }

    func copyMR(_ source: BackingTrack, to track: inout BackingTrack) throws {
        guard canUseMR(source, for: track), let guide = source.rowTiming?.guide else { throw BackingError.stale }
        try apply(guide.basis, start: guide.start, to: &track)
    }

    func apply(_ basis: AutomaticTiming.Basis, start: Double, to track: inout BackingTrack) throws {
        guard !track.usesLegacyTiming, track.matches(score) else { throw BackingError.stale }
        var timing = track.rowTiming ?? RowTiming(score: score)
        try timing.enable(basis, from: start, score: score)
        try validate(timing)
        track.rowTiming = timing
    }
}

extension BackingTrack {
    var suggestedStart: Double {
        guard videoID == nil, let start = detectedStart, start.isFinite, start > 0,
              let duration = mediaDuration, duration.isFinite,
              start + AutomaticTiming.minimumLineDuration < duration else { return 0 }
        return start
    }

    var startForRecordedTurns: Double {
        guard let first = rowTiming?.times.values.min(),
              first - suggestedStart >= AutomaticTiming.minimumLineDuration else { return 0 }
        return suggestedStart
    }
}
