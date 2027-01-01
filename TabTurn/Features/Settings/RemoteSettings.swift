import SwiftUI

struct RemoteSettings: View {
    enum Destination { case layout, backing, timing }
    let bindings: RemoteBindings
    let book: Repertoire
    let show: (Destination) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("keepScoreAwake") private var keepAwake = false
    @AppStorage("importRowLimit") private var importRowLimit = 0
    @AppStorage("paperTone") private var paperTone = PaperTone.light
    @State private var confirmingReset = false

    var body: some View {
        NavigationStack {
            Form {
                if let score = book.selection {
                    Section {
                        Button {
                            show(.layout)
                        } label: {
                            LabeledContent(localized("Score layout"), value: book.useRows ? localized("Fit to screen") : localized("Previous layout"))
                        }.accessibilityIdentifier("settingsLayout")
                        Button {
                            show(.backing)
                        } label: {
                            LabeledContent(localized("Page turns & practice"), value: book.backing?.scoreOnly == true ? localized("Score only") : book.backing?.active?.name ?? localized("Set up"))
                        }.accessibilityIdentifier("settingsBacking")
                        // A tab brings its own times.
                        if book.hasBacking, score.tab == nil {
                            Button(localized("Edit timing and loop a section")) { show(.timing) }
                                .accessibilityIdentifier("settingsTiming")
                        }
                        if !book.useRows {
                            fixedOverlap
                        }
                    } header: {
                        Text(localized("Current score · %1$@", score.title))
                    }
                }
                Section {
                    Picker(localized("Default lines per screen"), selection: $importRowLimit) {
                        Text(localized("Fit to screen")).tag(0)
                        ForEach(1...5, id: \.self) { n in Text(n == 1 ? localized("1 line") : localized("%1$@ lines", n)).tag(n) }
                    }
                    .accessibilityIdentifier("importRowLimit")
                    Picker(localized("Score paper"), selection: $paperTone) {
                        ForEach(PaperTone.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .accessibilityIdentifier("paperTone")
                    Toggle(localized("Keep screen on while reading"), isOn: $keepAwake)
                        .accessibilityIdentifier("keepAwake")
                    NavigationLink {
                        TurnSyncSettings(book: book)
                    } label: {
                        Label(localized("Sync page turns with iCloud"), systemImage: "icloud")
                    }.accessibilityIdentifier("syncSettings")
                    NavigationLink {
                        RightsNotice()
                    } label: {
                        Label(localized("Copyright & Privacy"), systemImage: "lock.shield")
                    }.accessibilityIdentifier("rightsNotice")
                    if let settings = URL(string: UIApplication.openSettingsURLString) {
                        Link(destination: settings) {
                            Label(localized("App language · iOS Settings"), systemImage: "globe")
                        }
                        .accessibilityIdentifier("languageSettings")
                    }
                    DisclosureGroup(localized("User guide")) {
                        Text(localized("Tap the title or Scores to switch scores. Use Timing for page turns and Layout to change how many lines you see."))
                        Text(localized("Tap either edge of the score or swipe to turn pages. When zoomed in, use the arrows or a pedal. In full screen, tap the center for settings."))
                        Text(localized("Tap the timer to choose how to mark turns. With “First line only”, tap once at the start of the second line to estimate the rest."))
                        Text(localized("Choose “Manual” to mark each screen or line. Go back to the start to follow your saved marks."))
                        Text(localized("Turn times are saved with the score. Add video or audio whenever you want to practice along."))
                    }.font(.body)
                } header: {
                    Text(localized("All scores · Display"))
                } footer: {
                    Text(localized("Dark paper inverts the score to reduce glare. The screen stays on during playback."))
                }
                remoteSections
            }
            .navigationTitle(localized("Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .persistentSheetActions()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(localized("Done")) { dismiss() }
                        .accessibilityIdentifier("done")
                }
            }
            .alert(localized("Restore default remote control buttons?"), isPresented: $confirmingReset) {
                Button(localized("Reset"), role: .destructive) { bindings.reset() }
                Button(localized("Cancel"), role: .cancel) {}
                    .keyboardShortcut(.defaultAction)
            } message: {
                Text(localized("Your key and volume button choices return to the defaults, and turning pages with volume buttons is turned off."))
            }
        }
    }

    @ViewBuilder private var fixedOverlap: some View {
        if book.usingArrangement {
            Picker(localized("Lines to keep from previous screen"), selection: book.overlapBinding) {
                Text(localized("None")).tag(0)
                Text(localized("1 line")).tag(1)
                Text(localized("2 lines")).tag(2)
            }
        } else {
            Toggle(localized("Keep the last line of the previous page"), isOn: Binding(
                get: { book.keepLastLine }, set: { book.keepLastLine = $0 }
            ))
        }
    }

    @ViewBuilder private var remoteSections: some View {
        Section {
            ForEach(RemoteButton.allCases.filter { $0 != .volumeUp && $0 != .volumeDown }, id: \.self) { button in
                row(button)
            }
        } header: {
            Text(localized("All scores · Keyboard and Bluetooth pedal"))
        } footer: {
            Text(localized("To turn pages without changing the volume, use your pedal’s arrow key or Page Up / Page Down mode."))
        }
        Section {
            Toggle(localized("Turn pages with volume buttons"), isOn: Binding(
                get: { bindings.volumeEnabled }, set: { bindings.volumeEnabled = $0 }
            ))
            .accessibilityIdentifier("volumeEnabled")
            if bindings.volumeEnabled {
                row(.volumeUp)
                row(.volumeDown)
            }
        } header: {
            Text(localized("Volume buttons (optional)"))
        } footer: {
            Text(localized("While a YouTube video is open, the buttons only adjust volume. With a score or audio file, enabling this option changes the volume as you turn pages."))
        }
        Section {
            Button(localized("Restore default remote control buttons"), role: .destructive) { confirmingReset = true }
                .disabled(!bindings.isChanged)
                .accessibilityIdentifier("reset")
        }
    }

    private func row(_ button: RemoteButton) -> some View {
        let selected = bindings[button]
        return Menu {
            ForEach(TurnAction.allCases, id: \.self) { action in
                Button {
                    bindings[button] = action
                } label: {
                    if action == selected {
                        Label(action.title, systemImage: "checkmark")
                    } else {
                        Text(action.title)
                    }
                }
                .accessibilityIdentifier("action.\(action.rawValue)")
            }
        } label: {
            HStack {
                Text(button.title).foregroundStyle(Color.primary)
                Spacer()
                Text(selected.title)
                    .foregroundStyle(selected == .off ? Color.secondary : Color.accentColor)
                Image(systemName: "chevron.up.chevron.down").font(.caption)
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(button.title)
        .accessibilityValue(selected.title)
        .accessibilityIdentifier("binding.\(button.rawValue)")
    }
}

private extension Repertoire {
    var overlapBinding: Binding<Int> {
        Binding(get: { self.useRows ? self.display.options.overlap : self.fixedOverlap }, set: {
            if self.useRows {
                self.display.options.overlap = $0
                self.storeDisplay()
            } else { self.fixedOverlap = $0 }
        })
    }
}
