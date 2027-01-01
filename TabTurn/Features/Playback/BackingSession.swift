import AVFoundation
import Observation
import UIKit

@MainActor @Observable
final class BackingSession {
    let store: BackingStore
    let score: SavedScore
    /// The times in a tab file. Nil for a PDF, whose times the player marks.
    private let fileClock: TabClock?
    var isTab: Bool { fileClock != nil }
    /// The bars of a tab on the clock that runs now. Nil while a recording has not been matched to them.
    private(set) var clock: TabClock?
    private let now: () -> ContinuousClock.Instant
    private let writer: UUID
    private(set) var tracks: [BackingTrack] = []
    private(set) var lastTrackID: UUID?
    private(set) var scoreTiming: ScoreTiming?
    private(set) var timingLoadFailed = false
    var scoreOnly: Bool { active?.scoreOnly == true }
    var hasScoreTiming: Bool { isTab || savedScoreTrack?.hasRecordedTiming == true }
    private(set) var savedScoreTrack: BackingTrack?
    private(set) var followingSaved = false
    private var lastMark = 0.0

    var orderedTracks: [BackingTrack] {
        guard let id = scoreOnly ? lastTrackID : (active?.id ?? lastTrackID), let first = tracks.first(where: { $0.id == id }) else { return tracks }
        return [first] + tracks.filter { $0.id != id }
    }

    private static func lastTrackKey(_ scoreID: UUID) -> String { "lastBacking.\(scoreID)" }

    private static func practiceKey(_ scoreID: UUID) -> String { "practice.\(scoreID)" }

    static func forgetPractice(for scoreID: UUID) {
        UserDefaults.standard.removeObject(forKey: practiceKey(scoreID))
    }

    static func forgetLastTrack(for scoreID: UUID) {
        UserDefaults.standard.removeObject(forKey: lastTrackKey(scoreID))
    }
    private(set) var active: BackingTrack? {
        didSet {
            pendingPDFVisit = nil
            lastMark = active?.lastTime ?? 0
            activeMatchesScore = active?.matches(score) ?? false
            clock = fileClock.flatMap { file in active.flatMap { Self.clock(of: $0, in: file) } }
            timeline = clock.map(PlaybackTimeline.init) ?? PlaybackTimeline(activeMatchesScore ? active?.rowTiming : nil)
            refreshEntrySummary()
            updateHighlight()
        }
    }
    private var timeline = PlaybackTimeline()
    // The score is immutable; every active replacement (including same-ID saves) revalidates it.
    private var activeMatchesScore = false
    private(set) var page = 0 { didSet { updateHighlight() } } // A screen index, not a row occurrence.
    private(set) var seconds = 0.0 { didSet { updateHighlight() } }
    private(set) var duration = 0.0
    private(set) var playing = false
    var videoReady: Bool { video?.ready == true }
    var videoFailed: Bool { video?.failed == true }
    private(set) var recording = false { didSet { updateHighlight() } }
    /// Beginning a measurement writes nothing. Seeking or changing tracks cancels it.
    private var firstLineStart: Double? { didSet { updateHighlight() } }
    private(set) var highlightedVisit: Int?
    var measuringFirstLine: Bool { firstLineStart != nil }
    /// A normal Play must keep manual turns available. Only an explicit adjustment
    /// enters measurement mode. A first-line end alone can use the media origin.
    private var firstLineReference: Double? {
        if let firstLineStart { return firstLineStart }
        guard page == 0, needsFirstLine else { return nil }
        return 0
    }
    var canFinishFirstLine: Bool {
        guard let start = firstLineReference else { return false }
        return seconds - start >= AutomaticTiming.minimumLineDuration && (duration <= 0 || seconds < duration)
    }
    var method: RecordingMethod { active?.recordingMethod ?? .screen }
    var needsFirstLine: Bool {
        activeMatchesScore && responsive && !usesLegacyTiming && rests.count > 1 &&
        (measuringFirstLine || (method == .firstLine && active?.rowTiming?.guide == nil))
    }
    var canChooseLines: Bool { rests.count > 1 }
    private(set) var rate = 1.0
    private(set) var rates: [Double] = []
    private(set) var loopStart: Double?
    private(set) var loopEnd: Double?
    private(set) var loading = false
    var message: String?
    private(set) var video: VideoPlayerBridge?
    private var audio: AVPlayer?
    var audioIdentity: ObjectIdentifier? { audio.map(ObjectIdentifier.init) }
    var usesLegacyTiming: Bool { active?.usesLegacyTiming ?? false }
    // Manual browsing lasts until the clock advances to a different screen or the
    // performer seeks. Keep the visit across multiple compact/expanded layouts.
    private var manualTurn: (visit: Int, clockPage: Int)?
    @ObservationIgnored private var pendingPDFVisit: PDFVisit?
    private var pendingSeek: UUID?
    private var entries: [Int] = []
    private var retained: [Int] = []
    private let rests: [Bool]
    private let rowBars: [Int]?
    let hasPrintedTempo: Bool
    private var responsive = false
    private(set) var loadFailed = false
    @ObservationIgnored private var clockTask: Task<Void, Never>?
    @ObservationIgnored private var anchor: (instant: ContinuousClock.Instant, seconds: Double)?
    /// The beginning of the bar a recording was last sent to, until it has moved on.
    @ObservationIgnored private var sought: Double?
    /// The last report of a video, which comes only a few times a second.
    @ObservationIgnored private var videoSample: (instant: ContinuousClock.Instant, seconds: Double)?

    /// `recounted` says that the bars of a tab were stored in another order than its file gives now.
    init(score: SavedScore, preview: Bool = false, clock: TabClock? = nil, recounted: Bool = false,
         device: UUID? = UIDevice.current.identifierForVendor, now: @escaping () -> ContinuousClock.Instant = { .now }) {
        store = BackingStore(score: score)
        self.score = score
        fileClock = clock
        self.now = now
        writer = TurnHistory.writer(for: score.id, on: device)
        hasPrintedTempo = score.arrangement != nil ||
            (score.printedMeter != .unsupported && score.printedTempo?.isValid == true &&
             AutomaticTiming.measures(in: score) != nil)
        rowBars = score.arrangement?.lines.map { $0.bars.count } ?? AutomaticTiming.measures(in: score)
        rests = score.arrangement?.lines.map(\.rests) ?? (score.rowSlices ?? score.slices).map { $0.rests == true }
        if !preview {
            loadTracks()
            if let clock { countMarks(in: clock.order, recounted: recounted) }
            loadScoreTiming()
        }
    }

    private func countMarks(in order: [Int], recounted: Bool) {
        var updated = tracks
        for index in updated.indices where updated[index].bars != nil && updated[index].barOrder != order {
            // Marks without an order come from a version that did not write it. Up to the first repeat all count alike.
            if recounted, updated[index].barOrder == nil { updated[index].barOrder = order.indices.prefix { order[$0] == $0 }.map { $0 } }
            updated[index].bars = updated[index].bars(in: order)
            updated[index].barOrder = updated[index].bars == nil ? nil : order
        }
        guard updated != tracks else { return }
        tracks = updated
        do { try store.save(updated) } catch { message = error.localizedDescription }
    }

    private func loadScoreTiming() {
        if isTab {
            savedScoreTrack = timed(BackingTrack(id: score.id, name: score.title, source: .score))
            return
        }
        do {
            var saved = try store.loadTiming()
            if saved == nil {
                // v10 kept a separate take on each reference. Never merge two performances.
                // Leave the original index intact so alternatives can still be copied.
                if let old = orderedTracks.lazy.compactMap({ ScoreTiming.imported($0, for: self.score) }).first {
                    try store.saveTiming(old, replacing: nil)
                    saved = old
                }
            }
            scoreTiming = saved
            savedScoreTrack = saved?.standalone(for: score)
            timingLoadFailed = false
        } catch {
            timingLoadFailed = true
            message = error.localizedDescription
        }
    }

    private static func clock(of track: BackingTrack, in file: TabClock) -> TabClock? {
        track.scoreOnly ? file : track.bars.flatMap(file.fitted)
    }

    /// A track of a tab with the times of its bars. They are worked out here and never saved.
    private func timed(_ track: BackingTrack) -> BackingTrack {
        guard let fileClock else { return track }
        var result = track
        result.method = .line
        result.rowTiming = Self.clock(of: track, in: fileClock).map { RowTiming(score: score, clock: $0) }
        return result
    }

    /// The player heard this bar begin. A newer mark wins over those it contradicts: music between two marks
    /// that would have to run at more than twice or less than half the tempo of the file.
    func mark(bar visit: Int) {
        guard let fileClock, !scoreOnly, score.rowSlices?.indices.contains(visit) == true else { return }
        let time = liveSeconds, instant = now()
        // These marks are made by hand. Nothing that is not on the recording may take their place.
        guard time >= 0, duration <= 0 || time <= duration else { return }
        if let lastTap, let clock {
            // A finger that bounces taps twice, on the wall and in the music.
            let half = clock.beat(at: lastTap.seconds) / 2
            if abs(time - lastTap.seconds) < half, elapsed(since: lastTap.instant) * rate < half { return }
        }
        lastTap = (instant, time)
        rewriteBars { bars in
            bars = bars.filter { other, heard in
                other != visit && 0.5...2 ~= (time - heard) / (fileClock.starts[visit] - fileClock.starts[other])
            }
            bars[visit] = time
        }
    }

    func clearBars() {
        lastTap = nil
        rewriteBars { $0 = [:] }
    }

    private func rewriteBars(_ change: (inout [Int: Double]) -> Void) {
        guard let id = active?.id, tracks.contains(where: { $0.id == id }) else { return }
        var changed: BackingTrack?
        do {
            try checkStore()
            tracks = try store.update { tracks in
                guard let index = tracks.firstIndex(where: { $0.id == id }) else { throw BackingError.missing }
                var bars = tracks[index].bars ?? [:]
                change(&bars)
                tracks[index].bars = bars.isEmpty ? nil : bars
                tracks[index].barOrder = bars.isEmpty ? nil : fileClock?.order
                changed = tracks[index]
            }
        } catch { message = error.localizedDescription; return }
        guard let changed else { return }
        clearLoop() // Its ends were taken from the times before.
        active = timed(changed)
        followingSaved = clock != nil
        follow(seconds, force: true)
    }

    /// The first bars of the lines on paper.
    @ObservationIgnored var lines: [Int] = [] { didSet { if lines != oldValue { updateTapBar() } } }
    /// What a tap means now: the nearest first beat of a line, or of a bar marked before, so that a late tap
    /// or a second one corrects its own.
    private(set) var tapBar = 0
    @ObservationIgnored private var lastTap: (instant: ContinuousClock.Instant, seconds: Double)?

    private func updateTapBar() {
        var bar = 0
        if let clock { bar = (lines + (active?.bars ?? [:]).keys).filter { $0 < clock.starts.count }.min { abs(clock.starts[$0] - seconds) < abs(clock.starts[$1] - seconds) } ?? 0 }
        if tapBar != bar { tapBar = bar }
    }

    /// Called by the actual reader, never by a preview, index search or import.
    /// Restoring a score does not start the clock, AVPlayer, WebKit or a consent flow.
    func restoreScoreTiming() {
        guard hasScoreTiming, let savedScoreTrack, savedScoreTrack.matches(score) else { return }
        do { try useScoreClock() }
        catch { message = error.localizedDescription }
    }

    func useScoreClock(method: RecordingMethod = .screen, keepPosition: Bool = false) throws {
        guard !timingLoadFailed else { throw ScoreTimingError.unreadable }
        var track = savedScoreTrack ?? BackingTrack(id: score.id, name: score.title, source: .score)
        guard track.matches(score) else { throw BackingError.stale }
        if !track.hasRecordedTiming { track.method = canChooseLines ? method : .screen }
        let position = keepPosition && !isTab ? seconds : 0, practice = keepPosition ? practice : nil
        let speed = keepPosition ? rate : scoreTiming?.practiceRate ?? 1
        if scoreOnly {
            // The reader sees the same score ID, so it won't send a new layout.
            // Keep the current row boundaries across a switch from marking to play.
            pause()
            recording = false
            firstLineStart = nil
            clearLoop()
            active = track
        } else {
            try select(track)
        }
        followingSaved = isTab || track.hasRecordedTiming
        if rates.contains(speed) { rate = speed }
        seek(position)
        if let practice { resume(practice) }
    }

    /// Where one is in a tab, how fast, and what is repeated. A recording and the file count their seconds
    /// differently, but the bars are the same.
    struct Practice: Codable, Equatable {
        var track: UUID?
        /// Only on a recording that is not matched yet, where no bar is known. They belong to that recording alone.
        var seconds: Double?
        var ends: [Double] = []
        var rate = 1.0
        /// Nothing at the start of the score alone, for a recording begins with its intro.
        var bar: TabClock.Turn?
        /// The first bar, and the last one once it is set.
        var loop: [TabClock.Turn] = []
    }

    private var practice: Practice? {
        guard isTab, let active else { return nil }
        var result = Practice(track: scoreOnly ? nil : active.id, rate: rate)
        guard let clock else {
            result.seconds = seconds
            result.ends = [loopStart, loopEnd].compactMap { $0 }
            return result
        }
        if seconds >= clock.starts[0], !(scoreOnly && seconds == 0) { result.bar = clock.turn(at: clock.place(at: seconds).visit) }
        result.loop = [loopStart, loopEnd?.nextDown].compactMap { $0.map { clock.turn(at: clock.place(at: $0).visit) } }
        return result
    }

    private func resume(_ practice: Practice) {
        // Only the video itself can tell whether it knows a speed of its own.
        if rates.contains(practice.rate) || waitsForPlay && 0.25...4 ~= practice.rate { rate = practice.rate }
        if let time = practice.seconds, practice.track == active?.id {
            seek(time)
            if let start = practice.ends.first { restoreLoop(from: start, to: practice.ends.dropFirst().first) }
        }
        guard let clock else { return }
        // A recording may begin after these bars, or end before them. A loop needs enough of them to go round.
        func isHeard(_ first: Int, _ last: Int, for least: Double) -> Bool { clock.starts[last + 1] > least && (duration <= 0 || clock.starts[first] < duration - least) }
        if let bar = practice.bar.flatMap(clock.place(of:)), isHeard(bar, bar, for: 0) { seek(clock.starts[bar]) }
        // A loop of which a bar is gone is no loop any more.
        let ends = practice.loop.compactMap(clock.place(of:))
        guard let first = ends.first, let last = ends.last, ends.count == practice.loop.count, first <= last, isHeard(first, last, for: 0.25) else { return }
        restoreLoop(from: max(0, clock.starts[first]), to: ends.count > 1 ? clock.starts[last + 1] : nil)
    }

    /// Kept for the next time this tab is opened, also after the app has ended.
    func keepPractice() {
        guard let practice else { return }
        if practice == Practice() { Self.forgetPractice(for: score.id) }
        else { UserDefaults.standard.set(try? JSONEncoder().encode(practice), forKey: Self.practiceKey(score.id)) }
    }

    /// Goes on where one had left. The recording is chosen again, but nothing sounds or connects before Play is pressed.
    func returnToPractice() {
        guard isTab, let data = UserDefaults.standard.data(forKey: Self.practiceKey(score.id)),
              let practice = try? JSONDecoder().decode(Practice.self, from: data) else { return }
        if let track = tracks.first(where: { $0.id == practice.track }), track.videoID == nil || YouTubeConsent.granted {
            do {
                try select(timed(track))
                followingSaved = clock != nil
                waitsForPlay = track.videoID != nil
            } catch { message = error.localizedDescription }
        }
        resume(practice)
    }

    /// Close the player first, even when timing data is unavailable.
    func stopReference() {
        if video != nil { finishVideoSetup() }
        if hasScoreTiming {
            do { try useScoreClock(keepPosition: true) }
            catch { disconnect(); message = error.localizedDescription }
        } else { disconnect() }
    }

    func resumeMarking() {
        followingSaved = false
    }

    func retryLoadingTracks() {
        guard loadFailed || timingLoadFailed else { return }
        loadTracks()
        loadScoreTiming()
    }

    private func loadTracks() {
        do {
            tracks = try store.load()
            loadFailed = false
            message = nil
            if let saved = UserDefaults.standard.string(forKey: Self.lastTrackKey(score.id)) {
                lastTrackID = tracks.first { $0.id.uuidString == saved }?.id
                if lastTrackID == nil { Self.forgetLastTrack(for: score.id) }
            }
        }
        catch {
            loadFailed = true
            message = "\(BackingError.unreadableStore.localizedDescription)\n\(error.localizedDescription)"
        }
    }

    deinit { clockTask?.cancel() }

    private var localPlayback: Bool { active != nil && video == nil && audio == nil }
    var clockLength: Double {
        if !scoreOnly { return duration }
        if let fileClock { return fileClock.end }
        if usesLegacyTiming { return lastMark }
        return max(lastMark, timeline.estimatedEnd ?? 0)
    }
    var seekLimit: Double { max(clockLength, lastMark, seconds, 0.1) }
    private var playbackLimit: Double {
        // An unaccompanied take has no media end. A partial recording cannot
        // impose its estimated length on someone who is still marking turns.
        if scoreOnly { return followingSaved && !recording && !measuringFirstLine ? clockLength : 0 }
        return duration > 0 ? duration : lastMark
    }
    private(set) var missingEntries: [Int] = []
    private(set) var estimatedEntries: [Int] = []

    /// The boundary list changes on reflow and edits, never on a media-time tick.
    private func refreshEntrySummary() {
        missingEntries = []
        estimatedEntries = []
        guard activeMatchesScore, !usesLegacyTiming, responsive else { return }
        for visit in entries.dropFirst() where active?.rowTiming?.time(for: visit) == nil {
            if availableTime(in: timeline, for: visit, timing: active?.rowTiming) == nil { missingEntries.append(visit) }
            else { estimatedEntries.append(visit) }
        }
    }

    /// Draft corrections can move neighboring estimates. They must not change playback
    /// or turn the other calculated values into saved marks when the sheet is closed.
    func editingTimes(for draft: RowTiming) -> [Int: Double] {
        var values = draft.times
        guard activeMatchesScore, !usesLegacyTiming, responsive, draft.matches(score) else { return values }
        let preview = PlaybackTimeline(draft)
        if let end = draft.time(for: 1) { values[1] = end }
        let editable = draft.guide == nil ? entries : Array(draft.order.indices)
        for visit in editable.dropFirst() where values[visit] == nil {
            values[visit] = availableTime(in: preview, for: visit, timing: draft)
        }
        return values
    }

    private func availableTime(in clock: PlaybackTimeline, for visit: Int, timing: RowTiming?) -> Double? {
        guard let time = clock.time(for: visit) else { return nil }
        if duration > 0, time >= duration, timing?.guide != nil, timing?.time(for: visit) == nil { return nil }
        return time
    }

    private func timedVisit(at time: Double) -> Int {
        // A line predicted precisely at EOF has no playing time. Keep the last audible
        // line selected, including through a subsequent rotation or seek to the end.
        if active?.rowTiming?.guide != nil, duration > 0, time >= duration {
            return timeline.visit(at: duration.nextDown)
        }
        return timeline.visit(at: time)
    }

    var startsOnTurn: Bool {
        activeMatchesScore && responsive && !usesLegacyTiming && !recording && !measuringFirstLine && !followingSaved &&
        method == .screen && active?.rowTiming?.guide == nil &&
        entries.count > 1 && active?.rowTiming?.times.isEmpty != false
    }

    var canRemeasure: Bool {
        activeMatchesScore && responsive && !recording && !measuringFirstLine &&
        active?.rowTiming?.guide?.firstEnd != nil && active?.rowTiming?.times.isEmpty == true
    }

    /// During a sequence of taps, keep the exact row, even when a second row
    /// appears in the same viewport and the playback clock is between samples.
    private var visibleVisit: Int {
        if let manualTurn { return manualTurn.visit }
        let visit = timedVisit(at: seconds)
        guard entries.indices.contains(page) else { return visit }
        // An early turn can leave the playing line above the first new line.
        if visit < entries[page] - retained[page] || (page + 1 < entries.count && visit >= entries[page + 1]) {
            return entries[page]
        }
        return visit
    }

    struct PDFVisit {
        let revision: UUID
        let index: Int
        let seconds: Double
        /// The performer had turned to another screen than the clock's.
        let held: Bool
    }

    private var markedPDFRows: RowTiming? {
        guard !isTab, scoreOnly, active?.id == score.id, activeMatchesScore, !usesLegacyTiming, hasScoreTiming else { return nil }
        return active?.rowTiming
    }

    var markedPDFVisit: PDFVisit? {
        if let pendingPDFVisit { return pendingPDFVisit }
        guard responsive, markedPDFRows != nil, let revision = scoreTiming?.revision else { return nil }
        let held = manualTurn != nil || page != clockPage(at: seconds, early: true)
        return PDFVisit(revision: revision, index: visibleVisit, seconds: seconds, held: held)
    }

    func returnToPDFVisit(_ visit: PDFVisit) {
        guard scoreTiming?.revision == visit.revision, markedPDFRows?.order.indices.contains(visit.index) == true else { return }
        pendingPDFVisit = visit
    }

    private func updateHighlight() {
        var visit: Int?
        if activeMatchesScore, !usesLegacyTiming, responsive, !isTab || clock != nil {
            if measuringFirstLine { visit = 0 }
            else if method == .line { visit = visibleVisit }
            else if needsFirstLine, seconds > 0, page == 0 { visit = 0 }
            else if !recording, let guide = active?.rowTiming?.guide, seconds >= guide.start {
                visit = timedVisit(at: seconds)
            }
        }
        // A recording may start before the music does.
        if let clock, manualTurn == nil, seconds < clock.starts[0] { visit = nil }
        if visit != highlightedVisit { highlightedVisit = visit }
        if isTab { updateTapBar() }
    }

    var timingStatus: String? {
        if isTab {
            guard !scoreOnly else { return nil }
            return active?.bars.map { localized("Matched at %1$@", $0.count) } ?? localized("Tap once as the bar begins")
        }
        if needsFirstLine {
            if page != 0 { return localized("Go back to the start") }
            return seconds > 0 ? localized("Tap once as line 2 begins") : localized("Play starts the first line")
        }
        if recording {
            let saved = recordedTime.map { localized("Saved %1$@", $0.playbackTime) } ?? localized("Marking turns")
            return method == .line ? localized("Line %1$@ · %2$@", visibleVisit + 1, saved) : saved
        }
        if let visit = highlightedVisit { return localized("Line %1$@ of %2$@", visit + 1, rests.count) }
        if startsOnTurn { return localized("Tap when you need the next page") }
        if !missingEntries.isEmpty { return localized("Unmarked · %1$@", missingEntries.count) }
        if let count = active?.rowTiming?.times.count, count > 0 { return localized("Marks saved · %1$@", count) }
        return nil
    }

    var timingInfo: String? {
        guard !usesLegacyTiming, responsive else { return nil }
        if needsFirstLine { return localized("Tap “End line 1” as the second line starts. For a long intro, tap “Start here” when you begin playing.") }
        if method == .firstLine {
            return rowBars == nil ? localized("The bar counts are unclear, so all lines are assumed to take the same time.") :
                localized("Estimates use the duration of the first line and the number of bars on each line. Your edits take priority.")
        }
        if method == .line { return localized("Mark the start of each new line. The page turns at the bottom of the screen.") }
        return localized("Mark each turn when you need the next screen. Return to the start to follow your marks.")
    }

    var timingWarning: String? {
        guard let active else { return nil }
        if !activeMatchesScore { return BackingError.stale.localizedDescription }
        if !usesLegacyTiming && !responsive && (active.rowTiming?.times.isEmpty == false || active.rowTiming?.guide != nil) {
            return BackingError.invalidLayout.localizedDescription
        }
        return nil
    }

    /// Reader supplies the first NEW occurrence and number of retained rows on each screen.
    func configure(entries next: [Int], retained carry: [Int], responsive: Bool) {
        let returning = pendingPDFVisit
        pendingPDFVisit = nil
        guard !usesLegacyTiming else { return }
        let count = score.arrangement?.lines.count ?? (score.rowSlices ?? score.slices).count
        guard responsive, next.first == 0, next.count == carry.count,
              zip(next, next.dropFirst()).allSatisfy({ $0.0 < $0.1 }),
              next.allSatisfy({ (0..<count).contains($0) }),
              zip(next, carry).allSatisfy({ $0.1 >= 0 && $0.1 <= $0.0 }) else {
            self.responsive = false
            firstLineStart = nil
            refreshEntrySummary()
            stopPlayback()
            message = BackingError.invalidLayout.localizedDescription
            return
        }
        guard !self.responsive || next != entries || carry != retained else { return }
        // A new viewport can pack the same visit onto a different screen. The clock
        // finds its own screen again; only a turn away from it has to be held.
        if let returning, !playing, followingSaved, markedPDFRows != nil {
            seconds = returning.seconds
            if returning.held { manualTurn = (returning.index, clockPage(at: seconds, early: true)) }
        }
        let visit: Int
        if measuringFirstLine { visit = 0 }
        else if let manualTurn { visit = manualTurn.visit }
        else if recording, entries.indices.contains(page) { visit = entries[page] }
        else { visit = timedVisit(at: seconds) }
        entries = next
        retained = carry
        self.responsive = true
        refreshEntrySummary()
        updateHighlight()
        if manualTurn == nil, !recording, !measuringFirstLine, activeMatchesScore {
            page = clockPage(at: seconds, early: true)
        } else {
            page = entries.pageContaining(visit)
        }
        if manualTurn != nil { manualTurn = (visit, clockPage(at: seconds, early: !recording)) }
        if !recording, let warning = timingWarning {
            stopPlayback()
            message = warning
        }
    }

    private func checkStore() throws {
        guard !loadFailed else { throw BackingError.unreadableStore }
    }

    func addVideo(_ link: String, title: String, method: RecordingMethod = .screen) throws {
        try checkStore()
        guard YouTubeConsent.granted else { throw BackingError.consentRequired }
        guard let id = BackingTrack.youtubeID(link) else { throw BackingError.invalidVideo }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let track = BackingTrack(name: name.isEmpty ? "YouTube · \(id)" : name, source: .youtube(id), method: method)
        try save(track)
        try selectForPlayback(track)
    }

    func connectSearchResult(_ link: String, name: String, method: RecordingMethod = .screen) throws {
        try checkStore()
        guard let id = YouTubeSearch.videoID(at: URL(string: link)) else { throw BackingError.invalidVideo }
        if let saved = orderedTracks.first(where: { $0.videoID == id && $0.matches(score) }) {
            try selectForPlayback(saved, method: method)
        } else {
            try addVideo(link, title: name, method: method)
        }
    }

    func selectForPlayback(_ track: BackingTrack, method: RecordingMethod? = nil) throws {
        guard track.videoID == nil || YouTubeConsent.granted else { throw BackingError.consentRequired }
        guard !timingLoadFailed else { throw ScoreTimingError.unreadable }
        if isTab {
            if active?.id != track.id {
                let practice = practice
                try select(timed(track))
                followingSaved = clock != nil
                if let practice { resume(practice) }
            }
            if track.videoID != nil { startVideoSetup() }
            return
        }
        if scoreTiming == nil && track.hasRecordedTiming { loadScoreTiming() }
        if active?.id != track.id {
            let fromScore = scoreOnly
            let priorTime = seconds
            let priorRate = rate
            var selected = scoreTiming?.applying(to: track) ?? track
            if !selected.usesLegacyTiming, selected.matches(score) {
                let chosen = selected.hasRecordedTiming ? selected.recordingMethod : (method ?? selected.recordingMethod)
                try TimingSetup(score: score, duration: track.mediaDuration ?? 0)
                    .choose(canChooseLines ? chosen : .screen, for: &selected)
            }
            try select(selected)
            followingSaved = selected.hasRecordedTiming
            if fromScore && followingSaved {
                if rates.contains(priorRate) { rate = priorRate }
                if priorTime > 0 { seek(priorTime) }
            }
        }
        if track.videoID != nil { startVideoSetup() }
    }

    func addAudio(_ url: URL, method: RecordingMethod = .screen) async throws {
        try checkStore()
        loading = true
        defer { loading = false }
        let track = try await store.importAudio(url, method: canChooseLines ? method : .screen)
        do { try Task.checkCancellation(); try save(track) }
        catch {
            if let file = track.audioURL(in: store.folder) { try FileManager.default.removeItem(at: file) }
            throw error
        }
        try selectForPlayback(track, method: method)
    }

    func saveEdits(_ track: BackingTrack) throws {
        guard track.id == active?.id else { throw BackingError.stale }
        let restart = method != track.recordingMethod || (needsFirstLine && measuringFirstLine) ||
            (track.rowTiming?.times.isEmpty != false && track.rowTiming?.guide == nil && active?.hasRecordedTiming == true)
        try persistTiming(track)
        if !track.hasRecordedTiming { followingSaved = false }
        if restart { rewind() }
        else if recording, recordedTime == nil { finishRecording() }
    }

    /// Called only for user changes, never when connecting or deleting media.
    private func persistTiming(_ track: BackingTrack) throws {
        guard !timingLoadFailed else { throw ScoreTimingError.unreadable }
        guard track.id == active?.id, track.matches(score) else { throw BackingError.stale }
        let next = ScoreTiming(track, rate: scoreTiming?.practiceRate ?? 1,
                               continuing: scoreTiming, writer: writer)
        try store.saveTiming(next, replacing: scoreTiming?.revision)
        scoreTiming = next
        savedScoreTrack = next.standalone(for: score)
        active = track
        if !recording { follow(seconds, force: true) }
    }

    // The media list contains reference files and untouched pre-migration takes.
    func save(_ track: BackingTrack) throws {
        try checkStore()
        tracks = try store.update { tracks in
            if let i = tracks.firstIndex(where: { $0.id == track.id }) { tracks[i] = track }
            else { tracks.append(track) }
        }
        if active?.id == track.id {
            active = track
            if !recording { follow(seconds, force: true) }
        }
    }

    func rename(_ track: BackingTrack, to title: String) throws {
        try checkStore()
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw BackingError.invalidName }
        // The picker may be showing an older snapshot. Updating the title must not rewind
        // a held page, start a player or write the old timing over the current one.
        tracks = try store.update { tracks in
            guard let i = tracks.firstIndex(where: { $0.id == track.id }) else { throw BackingError.missing }
            tracks[i].name = name
        }
        if active?.id == track.id { active?.name = name }
    }

    func remove(_ track: BackingTrack) throws {
        try checkStore()
        let remaining = try store.update { $0.removeAll { $0.id == track.id } }
        if active?.id == track.id {
            // A tab goes on alone where one is, as when the recording is switched off.
            let practice = practice
            disconnect()
            restoreScoreTiming()
            if let practice { resume(practice) }
        }
        tracks = remaining
        if lastTrackID == track.id {
            lastTrackID = nil
            Self.forgetLastTrack(for: score.id)
        }
        if let url = track.audioURL(in: store.folder), FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    private func validateSource(_ track: BackingTrack) throws {
        switch track.source {
        case .score: return
        case .audio:
            guard let file = track.audioURL(in: store.folder), FileManager.default.isReadableFile(atPath: file.path)
            else { throw BackingError.missing }
        case .youtube(let id):
            guard BackingTrack.validID(id) else { throw BackingError.invalidVideo }
        }
    }

    func select(_ track: BackingTrack) throws {
        if active?.id == track.id {
            if video != nil { finishVideoSetup() }
            return
        }
        try validateSource(track)
        disconnect()
        active = track // A mismatch disables timing; it NEVER clears the stored record.
        if !track.scoreOnly && tracks.contains(where: { $0.id == track.id }) {
            lastTrackID = track.id
            UserDefaults.standard.set(track.id.uuidString, forKey: Self.lastTrackKey(score.id))
        }
        if let length = track.mediaDuration, length.isFinite, length > 0 { duration = length }
        rates = ScoreTiming.localRates
        if let file = track.audioURL(in: store.folder) { audio = AVPlayer(url: file) }
        if !activeMatchesScore { message = BackingError.stale.localizedDescription }
    }

    func startResponsiveTiming() throws {
        guard var track = active else { return }
        if let timing = track.rowTiming, !timing.matches(score) { throw BackingError.stale }
        pause()
        firstLineStart = nil
        if track.rowTiming == nil { track.rowTiming = RowTiming(score: score) }
        track.prefersLegacyTiming = false
        try persistTiming(track)
        recording = false
        responsive = false
        entries = []
        retained = []
        refreshEntrySummary()
        rewind()
    }

    func useLegacyTiming() throws {
        guard var track = active, !track.cues.isEmpty else { return }
        pause()
        firstLineStart = nil
        track.prefersLegacyTiming = true
        try persistTiming(track)
        recording = false
        follow(seconds, force: true)
    }

    func startVideoSetup() {
        guard YouTubeConsent.granted else {
            message = BackingError.consentRequired.localizedDescription
            return
        }
        if videoFailed {
            video?.close()
            video = nil
        }
        guard video == nil, let id = active?.videoID else { return }
        pause()
        waitsForPlay = false
        rates = []
        video = VideoPlayerBridge(id: id, session: self)
    }

    func finishVideoSetup() {
        guard let bridge = video else { return }
        pause()
        firstLineStart = nil
        video = nil // Reject queued callbacks before dismantling the WebView.
        bridge.close()
        rates = ScoreTiming.localRates
        if !rates.contains(rate) { rate = 1 }
        recording = false
        if duration > 0, let track = tracks.first(where: { $0.id == active?.id }), track.mediaDuration != duration {
            do {
                tracks = try store.update { tracks in
                    guard let i = tracks.firstIndex(where: { $0.id == track.id }) else { return }
                    tracks[i].mediaDuration = duration
                }
                active?.mediaDuration = duration
            } catch { message = error.localizedDescription }
        }
        if let warning = timingWarning { message = warning }
    }

    func disconnect() {
        stopPlayback()
        let bridge = video
        video = nil
        bridge?.close()
        audio = nil
        firstLineStart = nil
        active = nil
        followingSaved = false
        seconds = 0
        duration = 0
        page = 0
        manualTurn = nil
        pendingSeek = nil
        sought = nil
        videoSample = nil
        lastTap = nil
        waitsForPlay = false
        startsWhenReady = false
        rate = 1
        rates = []
        recording = false
        responsive = false
        entries = []
        retained = []
        message = nil
        clearLoop()
    }

    private var mediaTime: Double {
        if pendingSeek == nil, let position = audio?.currentTime().seconds, position.isFinite, position >= 0 {
            return position
        }
        return seconds
    }

    /// An optional count-in adjustment. Starting normal playback needs no tap.
    func startLineHere() {
        guard needsFirstLine, page == 0, readyForMeasurement else { return }
        tick()
        if playbackLimit > 0 && seconds >= playbackLimit { seek(0) }
        beginFirstLine(at: mediaTime)
    }

    private var readyForMeasurement: Bool {
        if video != nil && !videoReady {
            message = localized("Tap again when the video is ready.")
            return false
        }
        if localPlayback && !scoreOnly && playbackLimit <= 0 {
            message = localized("Open the video to check its duration before adjusting the timing.")
            return false
        }
        return true
    }

    /// Rehearse the same first line without losing the old guide if interrupted.
    func remeasureFirstLine() {
        guard canRemeasure, let start = active?.rowTiming?.guide?.start, readyForMeasurement else { return }
        seek(start)
        beginFirstLine(at: start)
    }

    private func beginFirstLine(at start: Double) {
        clearLoop()
        manualTurn = nil
        firstLineStart = start
        page = 0
        if !playing { togglePlay() }
    }

    func finishFirstLine() {
        guard let start = firstLineReference, readyForMeasurement else { return }
        tick()
        let end = mediaTime
        guard firstLineReference == start, end.isFinite, end - start >= AutomaticTiming.minimumLineDuration,
              duration <= 0 || end < duration else { return }
        guard var track = active, activeMatchesScore, responsive, !usesLegacyTiming else { return }
        do {
            var timing = track.rowTiming ?? RowTiming(score: score)
            try timing.setFirstLine(start: start, end: end, score: score)
            track.method = .firstLine
            track.rowTiming = timing
            if duration > 0 { track.mediaDuration = duration }
            try persistTiming(track)
        } catch { pause(); message = error.localizedDescription; return }
        firstLineStart = nil
        recording = false
        if scoreOnly { followingSaved = true }
        manualTurn = nil
        follow(end, force: true)
    }

    /// Only show a saved mark, never a clock estimate for the visible page.
    var recordedTime: Double? {
        guard recording else { return nil }
        if method == .line { return active?.rowTiming?.times[visibleVisit] }
        guard page > 0 else { return nil }
        if usesLegacyTiming { return active?.time(for: page) }
        guard entries.indices.contains(page) else { return nil }
        return active?.rowTiming?.times[entries[page]]
    }

    private func isRecordable(_ time: Double) -> Bool {
        let mark = (time * 10).rounded() / 10
        return mark > (recordedTime ?? 0) && (duration <= 0 || mark < duration)
    }

    func hasNextMark(pageCount: Int) -> Bool {
        method == .line ? visibleVisit + 1 < rests.count : page + 1 < pageCount
    }

    func canRecordNextTurn(pageCount: Int) -> Bool {
        !followingSaved && activeMatchesScore && !needsFirstLine && hasNextMark(pageCount: pageCount) &&
            (video == nil || videoReady) && (usesLegacyTiming || (responsive && entries.count == pageCount)) &&
            isRecordable(seconds)
    }

    /// Stamp the next screen relative to the one the player can see. In particular,
    /// don't enter a mode that first jumps back to the predicted page or seeks the track.
    func recordNextTurn(pageCount: Int, wide: Bool) {
        guard canRecordNextTurn(pageCount: pageCount) else { return }
        if method == .line { recordNextLine() }
        else { turn(to: page + 1, wide: wide, record: true) }
    }

    /// One tap always means one new *visit*. A repeated PDF line can have
    /// several visits. Keep the sheet still until that visit leaves the viewport.
    private func recordNextLine() {
        guard var track = active else { return }
        let next = visibleVisit + 1
        guard rests.indices.contains(next), let destination = entries.lastIndex(where: { $0 <= next }) else { return }
        tick()
        let time = mediaTime
        guard isRecordable(time) else { return }
        do {
            try stamp(next, time: time, last: next == rests.count - 1, on: &track)
            try persistTiming(track)
        } catch { pause(); message = error.localizedDescription; return }
        recording = true
        manualTurn = (next, clockPage(at: seconds, early: false))
        page = destination
    }

    private func stamp(_ visit: Int, time: Double, last: Bool, on track: inout BackingTrack) throws {
        var timing = track.rowTiming ?? RowTiming(score: score)
        try timing.mark(visit: visit, at: time, endingAt: last ? duration : nil, enteringLastScreen: last)
        track.rowTiming = timing
        if duration > 0 { track.mediaDuration = duration }
    }

    func finishRecording() {
        guard recording else { return }
        // A paused tap can round up to the next tenth. Keep that page visible
        // until the clock reaches it rather than briefly bouncing back a page.
        let justMarked = recordedTime == (seconds * 10).rounded() / 10
        recording = false
        if scoreOnly { followingSaved = active?.hasRecordedTiming == true }
        if justMarked, let held = manualTurn {
            manualTurn = (held.visit, clockPage(at: seconds, early: true))
        } else {
            follow(seconds, force: true)
        }
    }

    func rewind() {
        recording = false
        if scoreOnly { followingSaved = isTab || active?.hasRecordedTiming == true }
        manualTurn = nil
        clearLoop()
        seek(0)
    }

    func turn(to target: Int, wide: Bool, record: Bool = false) {
        guard var track = active, target >= 0 else { return }
        if !usesLegacyTiming && (!responsive || !entries.indices.contains(target)) { return }
        // Only the legacy input contract used a plain forward turn as a stamp.
        // A new practice session must remain safe to browse with normal turns.
        let firstTap = track.method == nil && playing && startsOnTurn && target == page + 1
        if !followingSaved && (record || (track.method == nil && recording && method != .line) || firstTap) && target > page {
            do {
                guard activeMatchesScore else { throw BackingError.stale }
                tick()
                let time = mediaTime
                guard isRecordable(time) else { return }
                if usesLegacyTiming {
                    try track.mark(page: target, at: time)
                    track.order = score.arrangement == nil ? score.slices.map(\.id) : []
                    // The original wide layout remains pinned throughout a legacy recording.
                    if track.wide == nil { track.wide = wide }
                } else {
                    try stamp(entries[target], time: time, last: target == entries.count - 1, on: &track)
                }
                try persistTiming(track)
                recording = true
            } catch { pause(); message = error.localizedDescription; return }
        } else if !recording && (track.linked || (clock != nil && !playing)) {
            // A resting tab starts from the bar one has turned to. While it plays, a turn only looks ahead.
            if let time = time(forPage: target) { seek(time) }
            else { pause(); message = localized("This screen has no turn time yet. Tap to mark it when you’re ready.") }
        }
        firstLineStart = nil
        let clock = clockPage(at: seconds, early: !recording)
        manualTurn = recording || target != clock ? (usesLegacyTiming ? target : entries[target], clock) : nil
        page = target
    }

    private func time(forPage index: Int) -> Double? {
        guard let track = active, activeMatchesScore else { return nil }
        if usesLegacyTiming { return track.time(for: index) }
        guard responsive, entries.indices.contains(index) else { return nil }
        return availableTime(in: timeline, for: entries[index], timing: track.rowTiming)
    }

    /// A carried line is already on the previous screen. Its duration must not
    /// be charged a second time. An explicit lead can move a change into that line.
    private func boundary(_ index: Int, forecast: Bool) -> Double? {
        guard let track = active, entries.indices.contains(index) else { return nil }
        let visit = entries[index]
        if index == 0 { return track.rowTiming?.start ?? 0 }
        guard let time = time(forPage: index) else {
            return forecast ? timeline.forecast(for: visit) : nil
        }
        // In a fresh recording the tap is the actual transition. Silent rows
        // must not silently move it to an earlier line when replaying.
        if track.method != nil && track.lead == 0 { return time }
        func retainedStart(_ row: Int) -> Double? {
            if track.rowTiming?.guide != nil { return timeline.time(for: row) }
            return track.rowTiming?.time(for: row)
        }
        let kept = visit - retained[index]
        let floor = retained[index] > 0 ? retainedStart(kept) : nil
        var threshold = floor.map { max($0, time - track.lead) } ?? time
        if track.method == nil {
            var quiet = visit
            while quiet > kept, rests[quiet - 1] { quiet -= 1 }
            if quiet < visit, let start = retainedStart(quiet) { threshold = min(threshold, start) }
        }
        return threshold
    }

    private func clockPage(at time: Double, early: Bool) -> Int {
        guard let track = active, activeMatchesScore else { return page }
        if usesLegacyTiming { return early ? track.page(at: time) : track.cues.prefix { $0 <= time }.count }
        guard responsive else { return 0 }
        if let start = track.rowTiming?.start, time < start { return 0 }
        let visit = timedVisit(at: time)
        var target = entries.pageContaining(visit)
        if early && (track.lead != 0 || track.method == nil) {
            for index in entries.indices.dropFirst(target + 1) {
                guard let threshold = boundary(index, forecast: false), time >= threshold else { break }
                target = index
            }
        }
        return target
    }

    /// Match follow() exactly, including an early turn into a retained line.
    /// Never show a countdown for a mere end estimate or an unmarked tail.
    var nextTurnProgress: TurnProgress? {
        guard playing, !recording, !measuringFirstLine, activeMatchesScore, let active,
              manualTurn == nil else { return nil }
        let start: Double, end: Double
        if usesLegacyTiming {
            guard let from = active.time(for: page), let to = active.time(for: page + 1) else { return nil }
            start = page == 0 ? 0 : max(0, from - active.lead)
            end = to - active.lead
        } else {
            guard responsive, let from = boundary(page, forecast: false),
                  let to = boundary(page + 1, forecast: false) else { return nil }
            // The introduction is part of the wait for the first actual turn.
            start = page == 0 ? 0 : from
            end = to
        }
        guard duration <= 0 || end < duration, loopEnd.map({ end < $0 }) ?? true else { return nil }
        return TurnProgress(start: start, end: end, now: seconds, rate: rate)
    }

    var screenTiming: ScreenTiming? {
        guard responsive, !usesLegacyTiming, activeMatchesScore, !measuringFirstLine,
              let timing = active?.rowTiming, let scoreEnd = timeline.estimatedEnd,
              let start = boundary(page, forecast: true) else { return nil }
        let hasNext = entries.indices.contains(page + 1)
        let mediaEnd = scoreOnly ? nil : timing.endTime
        let rawEnd = hasNext ? boundary(page + 1, forecast: true) : (mediaEnd ?? scoreEnd)
        guard let rawEnd else { return nil }
        let end = duration > 0 ? min(duration, rawEnd) : rawEnd
        guard end > start else { return nil }
        let approximate = timing.time(for: entries[page]) == nil ||
            (hasNext ? timing.time(for: entries[page + 1]) == nil : mediaEnd == nil)
        let visit = visibleVisit
        var bar: Double?
        if let counts = timing.guide?.measures ?? timing.measuredBars ?? rowBars, counts.indices.contains(visit),
           let from = timeline.forecast(for: visit), let to = timeline.forecast(for: visit + 1) {
            bar = (to - from) / Double(counts[visit])
        }
        let waiting = hasNext && (recording || time(forPage: page + 1) == nil)
        return ScreenTiming(start: start, end: end, estimated: approximate,
                            waitingForTap: waiting, scoreEnd: scoreEnd, secondsPerBar: bar)
    }

    private func follow(_ time: Double, force: Bool = false) {
        guard !recording, !measuringFirstLine, activeMatchesScore else { return }
        let target = clockPage(at: time, early: true)
        if !force, let held = manualTurn, held.clockPage == target {
            // A deliberate browse to another screen lasts until the next clock boundary.
            // Only release a same-screen row that was waiting for rounding to catch up.
            if page != target || method != .line || timedVisit(at: time) < held.visit { return }
        }
        manualTurn = nil
        if page != target { page = target }
    }

    func observeAudio() async {
        guard let audio else { return }
        await AudioPlaybackObserver.observe(audio) {
            guard self.audio === audio else { return false }
            if let error = audio.currentItem?.error ?? audio.error {
                message = error.localizedDescription
                pause()
                return false
            }
            if pendingSeek == nil { sampleAudio(audio) }
            return true
        }
    }

    private func sampleAudio(_ player: AVPlayer) {
        update(time: player.currentTime().seconds, length: player.currentItem?.duration.seconds ?? 0,
               running: player.timeControlStatus == .playing)
    }

    func update(time: Double, length: Double, running: Bool) {
        guard active != nil, time.isFinite, time >= 0, time < 1_000_000_000 else { return }
        if length.isFinite, length > 0, length < 1_000_000_000, duration != length {
            duration = length
            if active?.rowTiming?.guide != nil { refreshEntrySummary() }
        }
        if video != nil { videoSample = (now(), time) }
        let limit = localPlayback ? playbackLimit : duration
        let reachedEnd = limit > 0 && time >= limit
        let wasPlaying = playing
        if playing != running { playing = running }
        // The music may end before B: a short recording, or a last turn that was moved. Players stop a little before the length they told.
        let end = min(loopEnd ?? .infinity, limit > 0 ? limit : .infinity)
        let stopped = limit > 0 && !running && wasPlaying && time >= limit - 0.25
        if let start = loopStart, loopEnd != nil, end - start > 0.25, stopped || (running && time >= end) {
            // What went past B belongs to the next round, or the loop falls behind a recording that runs beside it.
            seek(start + (running && seconds < end ? (time - end).truncatingRemainder(dividingBy: end - start) : 0))
            if !running { togglePlay() }
            return
        }
        var position = limit > 0 ? min(time, limit) : time
        // A player counts in steps and may stand a little before the bar it was sent to. That must not be the bar before.
        if let target = sought, position != target {
            if position < target, target - position < 0.002 { position = target } else { sought = nil }
        }
        if seconds != position { seconds = position }
        follow(seconds)
        if reachedEnd && (running || wasPlaying) {
            recording = false
            firstLineStart = nil
            stopPlayback()
            if localPlayback && !scoreOnly && duration == 0 {
                message = localized("Playback stopped at the last mark because the total length is unknown. Open the video to check its length.")
            }
        } else if running && !recording, let warning = timingWarning {
            stopPlayback()
            message = warning
        }
    }

    /// A video that was chosen the last time is opened by the first press of Play, and starts once it is there.
    @ObservationIgnored private var waitsForPlay = false
    @ObservationIgnored private var startsWhenReady = false

    func videoIsReady() {
        guard startsWhenReady else { return }
        startsWhenReady = false
        togglePlay()
    }

    func togglePlay() {
        guard active != nil else { return }
        if playing { pause(); return }
        if waitsForPlay {
            startVideoSetup()
            startsWhenReady = video != nil
            return
        }
        if videoFailed { startVideoSetup(); return }
        if !recording, let warning = timingWarning { message = warning; return }
        if localPlayback && !scoreOnly && playbackLimit <= 0 {
            message = localized("There are no marks or track length yet. Open the video and mark turns as you listen.")
            return
        }
        if video != nil && !videoReady { message = localized("Wait until the YouTube video is ready to play."); return }
        if playbackLimit > 0 && seconds >= playbackLimit { seek(0) }
        playing = true
        if let audio { audio.playImmediately(atRate: Float(rate)) }
        else if let video { video.send("playVideo()") }
        else {
            anchor = (now(), seconds)
            clockTask?.cancel()
            clockTask = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                    guard let self, self.playing, self.localPlayback else { return }
                    self.tick()
                }
            }
        }
    }

    /// Sampling uses elapsed monotonic time, not accumulated timer intervals.
    func tick() {
        guard localPlayback, playing, let anchor else { return }
        update(time: anchor.seconds + elapsed(since: anchor.instant) * rate, length: duration, running: true)
    }

    private func elapsed(since instant: ContinuousClock.Instant) -> Double {
        let elapsed = instant.duration(to: now()).components
        return max(0, Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18)
    }

    /// The clock at this instant, between two samples. Reading it neither turns nor saves anything.
    var liveSeconds: Double {
        guard playing, pendingSeek == nil else { return seconds }
        var time = seconds
        if let audio { time = audio.currentTime().seconds }
        else if let anchor { time = anchor.seconds + elapsed(since: anchor.instant) * rate }
        // A video that stops reporting must not run on by itself.
        else if let videoSample { time = videoSample.seconds + min(0.5, elapsed(since: videoSample.instant)) * rate }
        guard time.isFinite, time >= 0 else { return seconds }
        let limit = localPlayback ? playbackLimit : duration
        return min(time, (loopEnd ?? .infinity).nextDown, limit > 0 ? limit : .infinity)
    }

    func pause() {
        // Whoever leaves while a video is still connecting does not want to hear it later.
        startsWhenReady = false
        tick()
        stopPlayback()
    }

    private func stopPlayback() {
        clockTask?.cancel()
        clockTask = nil
        anchor = nil
        audio?.pause()
        video?.send("pauseVideo()")
        playing = false
    }

    func seek(_ requested: Double) {
        guard active != nil, requested.isFinite, requested < 1_000_000_000 else { return }
        pendingPDFVisit = nil
        firstLineStart = nil
        let target = max(0, min(requested, duration > 0 ? duration : requested))
        seconds = target
        sought = !localPlayback && clock?.starts.contains(target) == true ? target : nil
        manualTurn = nil
        if recording { page = clockPage(at: target, early: false) }
        else { follow(target, force: true) }
        if localPlayback && playing { anchor = (now(), target) }
        if let audio {
            let token = UUID()
            pendingSeek = token
            audio.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) {
                [weak self] _ in
                Task { @MainActor in
                    guard let self, self.pendingSeek == token, let player = self.audio else { return }
                    self.pendingSeek = nil
                    self.sampleAudio(player)
                }
            }
        } else { video?.seek(to: target) }
    }

    func updateRates(_ available: [Double], current: Double) {
        if available != rates {
            let supported = available.filter { $0.isFinite && $0 > 0 && $0 <= 4 }.sorted()
            if supported != rates { rates = supported }
        }
        if current != rate && current.isFinite && current > 0 && current <= 4 { rate = current }
    }

    func changeRate(_ next: Double) {
        guard rates.contains(next), next.isFinite, next > 0 else { return }
        tick()
        rate = next
        if localPlayback && playing { anchor = (now(), seconds) }
        if let audio, playing { audio.rate = Float(next) }
        video?.send("setPlaybackRate(\(next))")
    }

    func markLoop() {
        tick()
        if let clock {
            // Whole bars: a late tap must not make a loop that limps.
            let bar = clock.place(at: seconds).visit
            let from = max(0, clock.starts[bar])
            guard let start = loopStart, start <= from else { loopStart = from; return }
            loopEnd = clock.starts[bar + 1]
            seek(start)
            return
        }
        if let start = loopStart {
            guard seconds > start + 0.25 else { message = localized("Set B after point A."); return }
            loopEnd = seconds
            seek(start)
        } else { loopStart = seconds }
    }

    func clearLoop() { restoreLoop(from: nil, to: nil) }

    /// An editor that is cancelled gives back the ends it was opened with, and so does a tab one comes back to.
    func restoreLoop(from start: Double?, to end: Double?) { loopStart = start; loopEnd = end }
}
