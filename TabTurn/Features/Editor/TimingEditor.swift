import SwiftUI

/// The same choices appear before attaching a backing and when editing a saved one.
struct RecordingMethodSection: View {
    @Binding var method: RecordingMethod
    var heading = localized("How to mark turns")
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Section {
            VStack(spacing: 12) {
                let large = typeSize.isAccessibilitySize
                (large ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))) {
                    choice(.firstLine, localized("First line only"), localized("Estimate the rest"), "1.circle")
                    choice(.screen, localized("Manual"), localized("Save each tap"), "hand.tap")
                }
                if method != .firstLine, large {
                    // The segments of the system keep their small letters.
                    VStack(spacing: 8) {
                        unit(.screen, localized("Each screen"))
                        unit(.line, localized("Each line"))
                    }
                } else if method != .firstLine {
                    Picker(localized("Mark by"), selection: $method) {
                        Text(localized("Each screen")).tag(RecordingMethod.screen)
                        Text(localized("Each line")).tag(RecordingMethod.line)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("recordUnit")
                }
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            .listRowBackground(Color.clear)
        } header: { Text(heading) } footer: {
            switch method {
            case .firstLine: Text(localized("Tap once when the second line starts. This works best with a steady tempo."))
            case .line: Text(localized("Tap at the start of each new line. The highlight moves one line at a time and the page turns at the bottom."))
            case .screen: Text(localized("Tap when you need the next screen. The page turns immediately and the time is saved."))
            }
        }
    }

    private func unit(_ value: RecordingMethod, _ title: String) -> some View {
        Button { method = value } label: {
            HStack {
                Text(title).font(.body).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if method == value { Image(systemName: "checkmark").font(.body.bold()).foregroundStyle(Color.accentColor) }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(method == value ? .isSelected : [])
    }

    private func choice(_ value: RecordingMethod, _ title: String, _ note: String, _ symbol: String) -> some View {
        let selected = value == .firstLine ? method == .firstLine : method != .firstLine
        return Button {
            if !selected { method = value }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Image(systemName: symbol).font(.title3)
                    Spacer(minLength: 2)
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Color.segnoGold : Color.secondary.opacity(0.5))
                }
                Text(title).font(.headline).lineLimit(typeSize.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.78)
                Text(note).font(.caption).opacity(0.8).lineLimit(typeSize.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(selected ? Color.segnoCream : Color.primary)
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Color.segnoInk : Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 16))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityHint(note)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("method." + value.rawValue)
    }
}

extension BackingTrack {
    /// How many of the player's own marks clearing removes. The end of the first line counts once, estimates never.
    var recordedMarks: Int {
        if usesLegacyTiming { return cues.count }
        guard let rowTiming else { return 0 }
        let firstLineOnly = rowTiming.times[1] == nil && rowTiming.guide?.firstEnd != nil
        return rowTiming.times.count + (firstLineOnly ? 1 : 0)
    }
}

struct TimingEditor: View {
    let session: BackingSession
    @State private var track: BackingTrack
    @State private var original: BackingTrack
    @State private var loop: (start: Double?, end: Double?)
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?
    @State private var reset = false
    private var legacy: Bool { session.usesLegacyTiming }
    private var guide: AutomaticTiming? { legacy ? nil : track.rowTiming?.guide }
    private var start: Double { legacy ? 0 : track.rowTiming?.start ?? 0 }
    private var setup: TimingSetup { TimingSetup(score: session.score, duration: session.duration) }

    init(session: BackingSession, track: BackingTrack) {
        self.session = session
        _track = State(initialValue: track)
        _original = State(initialValue: track)
        _loop = State(initialValue: (session.loopStart, session.loopEnd))
    }

    var body: some View {
        NavigationStack {
            Form {
                if let warning = session.timingWarning {
                    Section { Text(warning).foregroundStyle(.orange) }
                } else if !legacy && session.canChooseLines {
                    RecordingMethodSection(method: Binding(
                        get: { track.recordingMethod },
                        set: { choice in
                            do { try setup.choose(choice, for: &track) }
                            catch { self.error = error.localizedDescription }
                        }
                    ))
                }
                if !legacy, session.timingWarning == nil {
                    if track.recordingMethod != original.recordingMethod {
                        Text(localized("Saving returns you to the start and keeps your manual marks."))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    if track == original, let screen = session.screenTiming {
                        Section(localized("Current screen")) {
                            LabeledContent(localized("Time on screen"), value: (screen.estimated ? localized("About ") : "") + (screen.duration / session.rate).compactSeconds)
                            if let bar = screen.secondsPerBar {
                                LabeledContent(localized("Average per bar"), value: localized("About %1$@", (bar / session.rate).compactSeconds))
                            }
                            LabeledContent(localized("Estimated end"), value: screen.scoreEnd.playbackTime)
                            if session.duration > 0 {
                                LabeledContent(localized("Track duration"), value: session.duration.playbackTime)
                            }
                            if session.rate != 1 {
                                Text(localized("Speed affects the displayed screen and bar durations. Marks are always saved at normal speed."))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }.monospacedDigit()
                    }
                    if let guide, guide.firstEnd != nil {
                        Section(localized("Intro")) {
                            Stepper {
                                Text(localized("First line starts · %1$@", guide.start.playbackTime)).monospacedDigit()
                            } onIncrement: { shift(to: (start * 10).rounded() / 10 + 0.1) }
                              onDecrement: { shift(to: max(0, (start * 10).rounded() / 10 - 0.1)) }
                            .accessibilityIdentifier("startOffset")
                            if session.seconds > 0 {
                                Button(localized("Start here · %1$@", session.seconds.playbackTime)) { shift(to: session.seconds) }
                                    .accessibilityIdentifier("useCurrentTime")
                            }
                        }
                    }
                }
                detailed
            }
            .navigationTitle(localized("Page turns and timing"))
            .navigationBarTitleDisplayMode(.inline)
            .persistentSheetActions()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(localized("Cancel")) { session.restoreLoop(from: loop.start, to: loop.end); dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(localized("Save")) {
                        guard session.active == original else {
                            error = localized("The score or its timing changed. Close this editor and reopen it to continue.")
                            return
                        }
                        do { try session.saveEdits(track); dismiss() }
                        catch { self.error = error.localizedDescription }
                    }.accessibilityIdentifier("saveTiming")
                }
            }
            .alert(localized("Check timing"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button(localized("OK"), role: .cancel) {}
            } message: { Text(error ?? "") }
            .alert(localized("Clear the marks for “%1$@” (%2$@)?", session.score.title, track.recordedMarks), isPresented: $reset) {
                Button(localized("Clear"), role: .destructive) {
                    if legacy { track.cues = [] }
                    else { track.rowTiming?.reset() }
                }
                Button(localized("Cancel"), role: .cancel) {}
                    .keyboardShortcut(.defaultAction)
            } message: { Text(resetMessage) }
        }
    }

    private var resetMessage: String {
        if legacy { return localized("Only marks for the previous layout are cleared. Nothing changes until you tap Save.") }
        let effect = localized("Nothing changes until you tap Save. If iCloud sync is on, they’re also cleared on your other devices.")
        return start > 0 ? localized("The start time of the first line is cleared too.") + "\n" + effect : effect
    }

    private func shift(to seconds: Double) {
        do { try setup.moveStart(seconds, in: &track) }
        catch { self.error = error.localizedDescription }
    }

    @ViewBuilder private var detailed: some View {
        Section {
            Stepper(localized("Turn early · %1$@s", track.lead.formatted()), value: $track.lead, in: 0...5, step: 0.1)
                .accessibilityIdentifier("leadTime")
            Toggle(localized("Seek when turning pages"), isOn: $track.linked)
                .accessibilityIdentifier("linkedSeek")
            DisclosureGroup(localized("Loop a section")) { loopControls }
        } header: { Text(track.name).lineLimit(1) } footer: {
            if legacy {
                Text(localized("Keeps the previous page numbers and layout. In Page turns & practice, switch to Fit to screen while keeping earlier marks."))
            } else if track.rowTiming != session.active?.rowTiming {
                Text(localized("When you save, the remaining times are recalculated from your changes."))
            } else if guide != nil {
                Text(localized("If all turns are off by the same amount, adjust the start of the first line."))
            } else if let info = session.timingInfo {
                Text(info)
            } else {
                Text(localized("Mark during playback to save that exact time."))
            }
        }
        Section(localized("Turn times · 0.1s steps")) {
            if guide == nil {
                Text(legacy ? localized("Page 1 · 0:00.0") : localized("First line · %1$@", start.playbackTime)).foregroundStyle(.secondary)
            }
            if legacy {
                ForEach(track.cues.indices, id: \.self) { i in
                    Stepper {
                        Text(localized("Page %1$@ · %2$@", i + 2, track.cues[i].playbackTime)).monospacedDigit()
                    } onIncrement: { adjust(i, 0.1) } onDecrement: { adjust(i, -0.1) }
                    .accessibilityIdentifier("legacyTime.\(i + 1)")
                }
            } else if let timing = track.rowTiming {
                rowTimes(timing)
            }
            if legacy ? !track.cues.isEmpty : track.rowTiming?.times.isEmpty == false {
                Button(localized("Remove last mark")) {
                    if legacy { track.cues.removeLast() }
                    else { track.rowTiming?.removeLast() }
                }.accessibilityIdentifier("removeLastTiming")
            }
            if legacy ? !track.cues.isEmpty : track.hasRecordedTiming {
                Button(localized("Clear all marks"), role: .destructive) { reset = true }
                    .accessibilityIdentifier("resetTiming")
            }
        }
    }

    @ViewBuilder private var loopControls: some View {
        if let start = session.loopStart {
            Text("A  \(start.playbackTime)   →   B  \(session.loopEnd?.playbackTime ?? localized("Not set"))")
                .monospacedDigit()
            Button(localized("Turn off loop")) { session.clearLoop() }
                .accessibilityIdentifier("clearBackingLoop")
        }
        if session.loopEnd == nil {
            Button(localized("Set %1$@ here · %2$@", session.loopStart == nil ? "A" : "B", session.seconds.playbackTime)) {
                session.markLoop()
            }.disabled(session.seconds <= (session.loopStart.map { $0 + 0.25 } ?? -1))
                .accessibilityIdentifier("markBackingLoop")
        }
    }

    private func adjust(_ index: Int, _ delta: Double) {
        let next = track.cues[index] + delta
        if session.duration > 0 && next >= session.duration { error = localized("Set a time before the track ends."); return }
        do { try track.mark(page: index + 1, at: next) }
        catch { self.error = error.localizedDescription }
    }

    private func rowTimes(_ timing: RowTiming) -> some View {
        let values = session.editingTimes(for: timing)
        return ForEach(values.sorted { $0.key < $1.key }, id: \.key) { visit, time in
            let estimated = timing.time(for: visit) == nil
            Stepper {
                HStack(spacing: 6) {
                    Text(localized("Line %1$@ · %2$@", visit + 1, time.playbackTime)).monospacedDigit()
                    if estimated {
                        Text(localized("Estimate")).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    }
                }
            } onIncrement: { adjustVisit(visit, from: time, by: 0.1) }
              onDecrement: { adjustVisit(visit, from: time, by: -0.1) }
            .accessibilityIdentifier(estimated ? "estimatedTime.\(visit)" : "rowTime.\(visit)")
        }
    }

    private func adjustVisit(_ visit: Int, from time: Double, by delta: Double) {
        guard var timing = track.rowTiming else { return }
        let next = (time * 10).rounded() / 10 + delta
        if session.duration > 0 && next >= session.duration { error = localized("Set a time before the track ends."); return }
        do {
            try timing.mark(visit: visit, at: next)
            track.rowTiming = timing
        } catch { self.error = error.localizedDescription }
    }
}
