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
    @State private var scrub: Double?
    @State private var width = CGFloat.infinity
    /// Scores marked since they were opened: each opening makes a new session. Full screen takes this bar away,
    /// so its own state could not tell when it comes back.
    private static let marked = NSHashTable<BackingSession>.weakObjects()

    var body: some View {
        // Short landscape keeps the paper: the name joins the transport row unless a video action needs its own row.
        let inline = verticalSizeClass == .compact && (session.active?.videoID == nil || session.video != nil)
        // A bar that shrinks as marking ends would pack the lines anew, just where the player has marked them.
        // The single row waits until the score is opened again.
        let replay = session.scoreOnly && session.followingSaved && session.timingWarning == nil && (session.isTab || !Self.marked.contains(session))
        // On a narrow screen the gaps give way before the words and the 44 points of a button do.
        let tight = width < (inline ? 620 : 360)
        Group {
            if replay {
                playbackBar(tight: tight).padding(.top, inline ? 4 : 12)
            } else {
                recordingBar(inline: inline, tight: tight)
            }
        }
        .frame(maxWidth: 640)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .tint(Color.segnoCream)
        .background(Color.segnoInk)
        .environment(\.colorScheme, .dark)
        .onChange(of: session.followingSaved ? nil : ObjectIdentifier(session), initial: true) { _, marking in
            if marking != nil { Self.marked.add(session) }
        }
    }

    /// Both bars end in a row of this height that begins with Play, so Play stays under the finger.
    private let rowHeight: CGFloat = 48

    /// A returning player gets one compact transport. Recording requires an
    /// explicit choice, so tapping a page or changing the music cannot edit a take.
    private func playbackBar(tight: Bool) -> some View {
        HStack(spacing: tight ? 4 : 8) {
            playButton
            PlaybackPosition(session: session, pageCount: pageCount, scrub: $scrub, style: .saved)
            RateMenu(session: session, width: tight ? 44 : 48, raised: false, makeCopy: makeCopy)
            Button { session.pause(); showPractice() } label: { ReaderTool.media }
                .accessibilityLabel(localized("Practice with video or audio"))
                .accessibilityIdentifier("practiceMedia")
            if session.isTab { loopButton } else { timingButton }
        }.frame(height: rowHeight)
    }

    /// Turning the device moves the tools and the name. The slider and the marking place keep their positions in
    /// this structure, because a chosen bar, its open wheel and a drag are lost with the view that holds them.
    private func recordingBar(inline: Bool, tight: Bool) -> some View {
        let gap: CGFloat = tight ? 4 : 8
        return VStack(spacing: 0) {
            if !inline {
                if let track = session.active { header(track) }
                Group {
                    if !session.usesLegacyTiming && session.canChooseLines {
                        ScreenReadout(session: session, pageCount: pageCount)
                    } else {
                        Color.clear
                    }
                }.frame(height: 19)
            }
            if let warning = session.timingWarning {
                Text(warning).font(.caption).foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("timingWarning")
            }
            HStack(alignment: .bottom, spacing: gap) {
                PlaybackPosition(session: session, pageCount: pageCount, scrub: $scrub, style: .recording(inline: inline))
                    .frame(height: inline ? 27 : 31)
                if !inline {
                    // These reach up over the line of text, which leaves them 44 points and 8 to the row below
                    // without making the bar any taller.
                    Group { tools(tight: tight, raised: true) }
                        .padding(.bottom, 6).frame(height: 31, alignment: .bottom)
                }
            }
            HStack(spacing: gap) {
                playButton
                if inline {
                    tools(tight: tight, raised: false)
                    if let track = session.active {
                        TrackStatus(session: session, track: track, inline: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        IntroControl(session: session)
                    }
                }
                recordingAction(width: inline ? (tight ? 120 : 152) : nil)
            }
            .frame(height: rowHeight)
            .background {
                // Otherwise a tap in the gap can open Adjust or record a turn.
                Color.clear.contentShape(Rectangle()).onTapGesture {}.accessibilityHidden(true)
            }
            .padding(.top, inline ? 0 : 2)
        }
    }

    /// One place for every action in time with the music. Its size never follows the words in it,
    /// and what opens an editor keeps its distance.
    @ViewBuilder private func recordingAction(width: CGFloat?) -> some View {
        Color.clear
            .frame(width: width, height: rowHeight)
            .overlay {
                if let paper, session.isTab {
                    // Another tab may have the same lines. Its button starts afresh all the same.
                    MatchBarButton(session: session, paper: paper, scrubbing: scrub != nil, scheme: scheme)
                        .id(ObjectIdentifier(session))
                } else {
                    MarkTurnButton(session: session, pageCount: pageCount, wide: wide,
                                   scrubbing: scrub != nil, showPractice: showPractice)
                }
            }
        Group {
            if paper != nil, session.isTab { loopButton } else { timingButton }
        }.padding(.leading, 8)
    }

    @ViewBuilder private func tools(tight: Bool, raised: Bool) -> some View {
        Button { session.seek(session.seconds - 10) } label: { symbol("gobackward.10", raised: raised) }
            .accessibilityLabel(localized("Back 10 seconds")).accessibilityIdentifier("backTen")
        Button { session.seek(session.seconds + 10) } label: { symbol("goforward.10", raised: raised) }
            .accessibilityLabel(localized("Forward 10 seconds")).accessibilityIdentifier("forwardTen")
        RateMenu(session: session, width: tight ? 44 : 48, raised: raised, makeCopy: makeCopy)
    }

    private var playButton: some View {
        Button { session.togglePlay() } label: {
            Image(systemName: session.videoFailed ? "arrow.clockwise" : session.playing ? "pause.fill" : "play.fill")
                .font(.title3)
                .frame(width: 48, height: 48)
                .modifier(GoldFill(shape: Circle()))
                .padding(.horizontal, 4).contentShape(Rectangle())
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

    private var timingButton: some View {
        Button { session.pause(); showingTiming = true } label: {
            ReaderTool.edit
        }
        .accessibilityLabel(localized("Edit page turns and timing")).accessibilityIdentifier("backingOptions")
    }

    private func header(_ track: BackingTrack) -> some View {
        HStack(spacing: 8) {
            TrackStatus(session: session, track: track, inline: false)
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

    private func symbol(_ name: String, raised: Bool) -> some View {
        Image(systemName: name).font(.title3).modifier(ToolArea(width: 44, raised: raised))
    }
}

/// 44 points to touch. A raised tool draws its sign near the lower edge, level with the slider beside it.
private struct ToolArea: ViewModifier {
    let width: CGFloat
    let raised: Bool

    func body(content: Content) -> some View {
        content
            .frame(width: width, height: raised ? 20 : 44)
            .padding(.top, raised ? 24 : 0)
            .contentShape(Rectangle())
    }
}

/// The system menu keeps its own readable colours over the dark panel.
private struct RateMenu: View {
    let session: BackingSession
    let width: CGFloat
    let raised: Bool
    let makeCopy: () -> Void

    var body: some View {
        Menu {
            Picker(localized("Playback speed"), selection: Binding(get: { session.rate }, set: { session.changeRate($0) })) {
                ForEach(session.rates, id: \.self) { rate in
                    Text(localized("%1$@×", rate.formatted())).tag(rate)
                }
            }
            .pickerStyle(.inline)
            if session.hasScoreTiming, !session.isTab {
                Section {
                    Button(localized("Create a practice copy"), systemImage: "plus.square.on.square") { session.pause(); makeCopy() }
                }
            }
            // Without the cancel role, which the system may leave out of what it draws.
            Section { Button(localized("Cancel")) {} }
        } label: {
            Text("\(session.rate.formatted())×").font(.subheadline.bold().monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.75)
                .modifier(ToolArea(width: width, raised: raised))
        }
        .menuOrder(.fixed)
        .disabled(session.rates.isEmpty)
        .accessibilityLabel(localized("Playback speed"))
        .accessibilityValue(localized("%1$@×", session.rate.formatted()))
        .accessibilityIdentifier("mediaRate")
    }
}

/// Gold means that a tap does something now. Until then the same shape is only outlined.
private struct GoldFill<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .foregroundStyle(isEnabled ? Color.segnoInk : Color.segnoCream.opacity(0.75))
            .background(isEnabled ? Color.segnoGold : Color.segnoInk, in: shape)
            .overlay { if !isEnabled { shape.strokeBorder(Color.segnoCream.opacity(0.6), lineWidth: 1.5) } }
    }
}

/// Fills the place it is given, so a longer word or translation moves nothing.
private struct ActionLabel: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.headline).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.72)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(GoldFill(shape: Capsule()))
            .contentShape(Rectangle())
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
        HStack(spacing: 8) {
            Button { wheel = bar; choosing = true } label: {
                Image(systemName: "chevron.up.chevron.down").font(.subheadline.bold()).frame(width: 44, height: 44).contentShape(Rectangle())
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
                    start(wheel, named: names[min(wheel, names.count - 1)]).frame(width: 220, height: 48)
                        .environment(\.colorScheme, .dark).accessibilityIdentifier("matchChosen")
                    if session.clock != nil {
                        Button(role: .destructive) {
                            session.clearBars()
                            chosen = nil
                            choosing = false
                        } label: {
                            Label(localized("Clear matched bars"), systemImage: "arrow.counterclockwise")
                                .font(.subheadline).frame(minWidth: 140, minHeight: 44).contentShape(Rectangle())
                        }
                        .padding(.top, 16).accessibilityIdentifier("clearBars")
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
            ActionLabel(title: localized("Bar %1$@ starts", name))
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
            Button { session.pause(); showPractice() } label: { ActionLabel(title: localized("Practice")) }
                .accessibilityIdentifier("practiceMedia")
        } else if session.needsFirstLine {
            Button { session.finishFirstLine() } label: { ActionLabel(title: localized("End line 1")) }
                .disabled(scrubbing || !session.canFinishFirstLine || (session.video != nil && !session.videoReady))
                .accessibilityHint(localized("Tap when the second line starts to estimate the rest."))
                .accessibilityIdentifier("finishFirstLine")
        } else if session.method == .firstLine {
            if session.canRemeasure {
                Button { session.remeasureFirstLine() } label: {
                    Label(localized("Retime"), systemImage: "arrow.counterclockwise")
                        .font(.headline).lineLimit(1).minimumScaleFactor(0.74)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                }
                .disabled(scrubbing || (session.video != nil && !session.videoReady))
                .accessibilityHint(localized("Returns to the first line. Your timing stays saved until you mark its end."))
                .accessibilityIdentifier("remeasureLine")
            }
        } else {
            let last = !session.hasNextMark(pageCount: pageCount)
            let line = session.method == .line
            Button { session.recordNextTurn(pageCount: pageCount, wide: wide) } label: {
                ActionLabel(title: line ? (last ? localized("Last line") : localized("Mark next line")) : (last ? localized("Last page") : localized("Mark turn")))
            }
            .disabled(scrubbing || !session.canRecordNextTurn(pageCount: pageCount))
            .accessibilityHint(line ? localized("Save the current time and move to the next line.") : localized("Save the current time and move to the next screen."))
            .accessibilityIdentifier("recordTurns")
        }
    }
}

private struct TrackStatus: View {
    let session: BackingSession
    let track: BackingTrack
    /// In the transport row, where the marking place leaves less room.
    let inline: Bool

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
            Group {
                if inline {
                    // What to do next may take a second line, and the name yields its own to that.
                    ViewThatFits(in: .vertical) {
                        trackInfo
                        if hasGuidance { guidance }
                    }
                } else {
                    trackInfo
                }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var trackInfo: some View {
        VStack(alignment: .leading, spacing: inline ? 0 : 2) {
            Text(track.name).fontWeight(.semibold).foregroundStyle(.primary).lineLimit(1)
                .accessibilityLabel(track.scoreOnly ? track.name : localized("Current track, %1$@", track.name))
                .accessibilityIdentifier("currentBacking")
            guidance
        }
    }

    private var hasGuidance: Bool {
        session.videoFailed || (track.scoreOnly && !track.hasRecordedTiming && !session.playing) ||
            (track.videoID != nil && session.video == nil) || (session.timingWarning == nil && session.timingStatus != nil)
    }

    @ViewBuilder private var guidance: some View {
        Group {
            if session.videoFailed {
                Text(localized("Reconnect or pick another video"))
            } else if track.scoreOnly && !track.hasRecordedTiming && !session.playing {
                Text(localized("Tap Play to start the timer"))
            } else if track.videoID != nil && session.video == nil {
                Text(localized("Turning pages silently"))
            } else if session.timingWarning == nil, let status = session.timingStatus {
                Text(status)
                    .foregroundStyle(session.measuringFirstLine ? Color.segnoGold : Color.segnoCream)
                    .accessibilityLabel(status)
                    .accessibilityHint(session.timingInfo ?? "")
                    .accessibilityIdentifier("timingProgress")
            }
        }
        .lineLimit(inline ? 2 : 1).minimumScaleFactor(0.75)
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
