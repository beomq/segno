import SwiftUI

/// The transport is one ink panel in both appearances, so it reads as a separate device under the paper.
struct BackingControls: View {
    let session: BackingSession
    let pageCount: Int
    /// The bars of an open tab.
    let paper: TabPaper?
    let wide: Bool
    @Binding var showingTiming: Bool
    let showPractice: () -> Void
    let makeCopy: () -> Void
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.colorScheme) private var scheme
    @State private var choosingRate = false
    @State private var scrub: Double?

    var body: some View {
        // Short landscape keeps the paper: the name joins the transport row unless a video action needs its own row.
        let inline = verticalSizeClass == .compact && (session.active?.videoID == nil || session.video != nil)
        Group {
            if session.scoreOnly && session.followingSaved && session.timingWarning == nil {
                playbackBar
            } else {
                recordingBar(inline: inline)
            }
        }
        .frame(maxWidth: 640)
        .padding(.horizontal, 12).padding(.top, inline ? 0 : 8)
        .frame(maxWidth: .infinity)
        .tint(Color.segnoCream)
        .background(Color.segnoInk)
        .environment(\.colorScheme, .dark)
    }

    /// A returning player gets one compact transport. Recording requires an
    /// explicit choice, so tapping a page or changing the music cannot edit a take.
    private var playbackBar: some View {
        HStack(spacing: 2) {
            playButton
            PlaybackPosition(session: session, pageCount: pageCount, scrub: $scrub, style: .saved)
                .padding(.horizontal, 4)
            rateButton
            Button { session.pause(); showPractice() } label: { ReaderTool.media }
                .accessibilityLabel(localized("Practice with video or audio"))
                .accessibilityIdentifier("practiceMedia")
            if session.isTab { loopButton } else { timingButton }
        }.padding(.vertical, 4)
    }

    private func recordingBar(inline: Bool) -> some View {
        VStack(spacing: 0) {
            if !inline, let track = session.active { header(track) }
            if !inline, !session.usesLegacyTiming && session.canChooseLines {
                ScreenReadout(session: session, pageCount: pageCount).frame(height: 19)
            }
            if let warning = session.timingWarning {
                Text(warning).font(.caption).foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("timingWarning")
            }
            PlaybackPosition(session: session, pageCount: pageCount, scrub: $scrub, style: .recording(inline: inline))
            HStack(spacing: 0) {
                Button { session.seek(session.seconds - 10) } label: { symbol("gobackward.10") }
                    .accessibilityLabel(localized("Back 10 seconds")).accessibilityIdentifier("backTen")
                playButton
                Button { session.seek(session.seconds + 10) } label: { symbol("goforward.10") }
                    .accessibilityLabel(localized("Forward 10 seconds")).accessibilityIdentifier("forwardTen")
                rateButton
                if inline, let track = session.active {
                    TrackStatus(session: session, track: track).padding(.horizontal, 8)
                    IntroControl(session: session)
                }
                Spacer(minLength: 0)
                if let paper, session.isTab {
                    // Another tab may have the same lines. Its button starts afresh all the same.
                    MatchBarButton(session: session, paper: paper, scrubbing: scrub != nil, scheme: scheme)
                        .id(ObjectIdentifier(session))
                    loopButton
                } else {
                    MarkTurnButton(session: session, pageCount: pageCount, wide: wide,
                                   scrubbing: scrub != nil, showPractice: showPractice)
                    timingButton
                }
            }
        }
    }

    private var playButton: some View {
        Button { session.togglePlay() } label: {
            Image(systemName: session.videoFailed ? "arrow.clockwise" : session.playing ? "pause.fill" : "play.fill")
                .font(.title3).foregroundStyle(Color.segnoInk)
                .frame(width: 44, height: 44)
                .background(Color.segnoGold, in: Circle())
                .padding(.horizontal, 6)
        }
        .accessibilityLabel(session.videoFailed ? localized("Reconnect video") : session.playing ? localized("Pause") : session.scoreOnly ? localized("Play score") : localized("Play backing track"))
        .accessibilityIdentifier("playBacking")
        .disabled(session.video != nil && !session.videoReady && !session.videoFailed)
    }

    /// The first tap takes the start of this bar, the second the end of the bar then playing, the third lets go.
    private var loopButton: some View {
        Button { if session.loopEnd == nil { session.markLoop() } else { session.clearLoop() } } label: {
            ReaderTool.loop.captioned(loopedBars ?? ReaderTool.loop.caption)
                .foregroundStyle(session.loopStart == nil ? Color.segnoCream : Color.segnoGold)
        }
        .accessibilityLabel(session.loopStart == nil ? localized("Loop from this bar") : session.loopEnd == nil ? localized("Loop to this bar") : localized("Turn off loop"))
        .accessibilityValue(loopedBars ?? "")
        .accessibilityIdentifier("loopBars")
    }

    private var loopedBars: String? {
        guard let start = session.loopStart else { return nil }
        guard let clock = session.clock, let paper else { return session.loopEnd == nil ? "A–" : "A–B" }
        func number(at seconds: Double) -> String { paper.number(of: clock.place(at: seconds).visit).map(String.init) ?? "" }
        return "\(number(at: start))–\(session.loopEnd.map { number(at: $0.nextDown) } ?? "")"
    }

    private var rateButton: some View {
        Button { choosingRate = true } label: {
            Text("\(session.rate.formatted())×").font(.subheadline.bold().monospacedDigit())
                .frame(minWidth: 44, minHeight: 44)
        }
        .tint(Color.segnoCream)
        .disabled(session.rates.isEmpty)
        .environment(\.colorScheme, .dark)
        .accessibilityLabel(localized("Playback speed"))
        .accessibilityValue(localized("%1$@×", session.rate.formatted()))
        .accessibilityIdentifier("mediaRate")
        .confirmationDialog(localized("Playback speed"), isPresented: $choosingRate, titleVisibility: .visible) {
            ForEach(session.rates, id: \.self) { rate in
                Button(localized("%1$@×", rate.formatted())) { session.changeRate(rate) }
            }
            if session.hasScoreTiming, !session.isTab {
                Button(localized("Create a practice copy")) { session.pause(); makeCopy() }
            }
            Button(localized("Cancel"), role: .cancel) {}
        }
        // The dialog opens over the score. The panel's cream and dark colours can't be read there.
        .tint(Color.accentColor)
        .environment(\.colorScheme, scheme)
    }

    private var timingButton: some View {
        Button { session.pause(); showingTiming = true } label: {
            ReaderTool.edit
        }
        .accessibilityLabel(localized("Edit page turns and timing")).accessibilityIdentifier("backingOptions")
    }

    private func header(_ track: BackingTrack) -> some View {
        HStack(spacing: 8) {
            TrackStatus(session: session, track: track)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            if track.videoID != nil && session.video == nil {
                Button(localized("Open video")) { session.startVideoSetup() }
                    .font(.caption).frame(minHeight: 44)
                    .accessibilityIdentifier("returnVideoSetup")
            }
            IntroControl(session: session)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                ElapsedTime(session: session, scrub: scrub).font(.title3.weight(.semibold))
                TrackDuration(session: session).font(.caption)
            }
            .fixedSize()
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).font(.title3).frame(width: 44, height: 44)
    }
}

/// One tap on the first beat of a bar matches a recording to the tab. More taps, as new lines begin, correct a tempo that breathes.
private struct MatchBarButton: View {
    let session: BackingSession
    let paper: TabPaper
    let scrubbing: Bool
    let scheme: ColorScheme
    @State private var chosen: Int?
    @State private var choosing = false
    /// The wheel keeps its own place. The music going on behind it must not turn it.
    @State private var wheel = 0

    var body: some View {
        let bars = paper.rows.flatMap(\.bars).map(\.number), names = names(bars)
        let bar = min(chosen ?? session.tapBar, bars.count - 1)
        HStack(spacing: 0) {
            Button { wheel = bar; choosing = true } label: {
                Image(systemName: "chevron.up.chevron.down").font(.subheadline.bold()).frame(width: 30, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(localized("Choose the bar"))
            .accessibilityIdentifier("chooseBar")
            .popover(isPresented: $choosing) {
                VStack(spacing: 0) {
                    Picker(localized("Choose the bar"), selection: $wheel) {
                        ForEach(names.indices, id: \.self) { Text(localized("Bars %1$@", names[$0])).tag($0) }
                    }
                    .pickerStyle(.wheel).labelsHidden().frame(width: 220, height: 150)
                    // A tap outside only closes this. The beat must not be lost to that.
                    start(wheel, named: names[min(wheel, names.count - 1)]).environment(\.colorScheme, .dark).accessibilityIdentifier("matchChosen")
                    if session.clock != nil {
                        Button(localized("Clear matched bars"), systemImage: "arrow.counterclockwise", role: .destructive) {
                            session.clearBars()
                            chosen = nil
                            choosing = false
                        }
                        .font(.subheadline).frame(minHeight: 44).accessibilityIdentifier("clearBars")
                    }
                }
                .padding(8)
                .onChange(of: wheel) { chosen = wheel }
                .presentationCompactAdaptation(.popover)
                .tint(Color.accentColor)
                .environment(\.colorScheme, scheme)
            }
            start(bar, named: names[bar]).accessibilityIdentifier("matchBar")
        }
        .onChange(of: paper.rows.map { $0.bars[0].visit }, initial: true) { session.lines = $1 }
    }

    private func start(_ bar: Int, named name: String) -> some View {
        Button {
            session.mark(bar: bar)
            chosen = nil
            choosing = false
        } label: {
            Text(localized("Bar %1$@ starts", name))
                .font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.72)
                .padding(.horizontal, 10).frame(minHeight: 36)
                .foregroundStyle(Color.segnoInk)
                .background(Color.segnoGold, in: Capsule())
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .disabled(scrubbing || (session.video != nil && !session.videoReady))
        .accessibilityHint(localized("Tap on its first beat. The tempo in the file carries on from there."))
    }

    /// A repeat plays the same printed bar again.
    private func names(_ bars: [Int]) -> [String] {
        var heard: [Int: Int] = [:]
        return bars.map { bar in
            heard[bar, default: 0] += 1
            return heard[bar] == 1 ? "\(bar)" : "\(bar) (\(heard[bar]!))"
        }
    }
}

private struct MarkTurnButton: View {
    let session: BackingSession
    let pageCount: Int
    let wide: Bool
    let scrubbing: Bool
    let showPractice: () -> Void

    /// The first row, every row and every viewport share one action position.
    var body: some View {
        if session.followingSaved && !session.measuringFirstLine {
            Button { session.pause(); showPractice() } label: { primaryLabel(localized("Practice")) }
                .accessibilityIdentifier("practiceMedia")
        } else if session.needsFirstLine {
            Button { session.finishFirstLine() } label: { primaryLabel(localized("End line 1")) }
                .disabled(scrubbing || !session.canFinishFirstLine || (session.video != nil && !session.videoReady))
                .accessibilityHint(localized("Tap when the second line starts to estimate the rest."))
                .accessibilityIdentifier("finishFirstLine")
        } else if session.method == .firstLine {
            if session.canRemeasure {
                Button { session.remeasureFirstLine() } label: {
                    Label(localized("Retime"), systemImage: "arrow.counterclockwise")
                        .font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.74)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .disabled(scrubbing || (session.video != nil && !session.videoReady))
                .accessibilityHint(localized("Returns to the first line. Your timing stays saved until you mark its end."))
                .accessibilityIdentifier("remeasureLine")
            }
        } else {
            let last = !session.hasNextMark(pageCount: pageCount)
            let line = session.method == .line
            Button { session.recordNextTurn(pageCount: pageCount, wide: wide) } label: {
                primaryLabel(line ? (last ? localized("Last line") : localized("Mark next line")) : (last ? localized("Last page") : localized("Mark turn")))
            }
            .disabled(scrubbing || !session.canRecordNextTurn(pageCount: pageCount))
            .accessibilityHint(line ? localized("Save the current time and move to the next line.") : localized("Save the current time and move to the next screen."))
            .accessibilityIdentifier("recordTurns")
        }
    }

    private func primaryLabel(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.72)
            .padding(.horizontal, 12).frame(minHeight: 36)
            .foregroundStyle(Color.segnoInk)
            .background(Color.segnoGold, in: Capsule())
            .frame(minHeight: 44).contentShape(Rectangle())
    }
}

private struct TrackStatus: View {
    let session: BackingSession
    let track: BackingTrack

    /// Put tap guidance next to the transport even if a long filename takes the whole first line.
    var body: some View {
        if session.recording {
            Button { session.finishRecording() } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Label(localized("Done marking"), systemImage: "stop.circle").font(.subheadline.bold())
                    Text(session.timingStatus ?? "").font(.caption.monospacedDigit()).foregroundStyle(Color.segnoGold)
                }
                .lineLimit(1).minimumScaleFactor(0.8).frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(localized("Done marking"))
            .accessibilityValue(session.timingStatus ?? "")
            .accessibilityHint(localized("Follow the turn times saved with this score."))
            .accessibilityIdentifier("finishRecording")
        } else {
            trackInfo(track)
        }
    }

    private func trackInfo(_ track: BackingTrack) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(track.name).fontWeight(.semibold).foregroundStyle(.primary).lineLimit(1)
                .accessibilityLabel(track.scoreOnly ? track.name : localized("Current track, %1$@", track.name))
                .accessibilityIdentifier("currentBacking")
            if session.videoFailed {
                Text(localized("Reconnect or pick another video")).lineLimit(1).minimumScaleFactor(0.75)
            } else if track.scoreOnly && !track.hasRecordedTiming && !session.playing {
                Text(localized("Tap Play to start the timer")).lineLimit(1)
            } else if track.videoID != nil && session.video == nil {
                Text(localized("Turning pages silently")).lineLimit(1)
            } else if session.timingWarning == nil, let status = session.timingStatus {
                Text(status).lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(session.measuringFirstLine ? Color.segnoGold : Color.segnoCream)
                    .accessibilityLabel(status)
                    .accessibilityHint(session.timingInfo ?? "")
                    .accessibilityIdentifier("timingProgress")
            }
        }
        .font(.caption).foregroundStyle(.secondary)
    }
}

private struct IntroControl: View {
    let session: BackingSession

    var body: some View {
        if session.needsFirstLine && session.page == 0 && session.seconds > 0 && !session.videoFailed {
            Button { session.startLineHere() } label: {
                Text(session.measuringFirstLine ? localized("Reset start") : localized("Start here"))
                    .font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.77)
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
            .foregroundStyle(Color.segnoGold)
            .accessibilityHint(localized("Skip the intro and time the first line from here."))
            .accessibilityIdentifier("firstLineHere")
        }
    }
}
