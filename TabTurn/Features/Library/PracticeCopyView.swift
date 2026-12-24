import SwiftUI

/// Rehearsal versions are independent scores, not alternate soundtracks.
struct PracticeCopyView: View {
    let book: Repertoire
    let title: String
    let timing: ScoreTiming?
    let done: () -> Void
    @State private var keepTiming: Bool
    @State private var rate: Double
    @State private var saving = false
    @State private var error: String?

    init(book: Repertoire, title: String, timing: ScoreTiming?, rate: Double, done: @escaping () -> Void) {
        self.book = book
        self.title = title
        self.timing = timing
        self.done = done
        _keepTiming = State(initialValue: timing != nil)
        _rate = State(initialValue: rate != 1 && ScoreTiming.localRates.contains(rate) ? rate : 0.75)
    }

    var body: some View {
        Form {
            Section {
                Label(title, systemImage: "music.note.list").font(.headline).lineLimit(3)
                if timing != nil {
                    Toggle(localized("Copy page turn timing"), isOn: $keepTiming)
                        .accessibilityIdentifier("keepTiming")
                }
            } footer: {
                Text(localized("Keeps the line layout and repeats. Videos and audio files aren’t copied."))
            }
            if keepTiming, let timing {
                Section {
                    VStack(spacing: 16) {
                        Text("\(rate.formatted())×")
                            .font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                            .accessibilityIdentifier("copySpeed")
                        Picker(localized("Practice speed"), selection: $rate) {
                            ForEach(ScoreTiming.localRates, id: \.self) { value in
                                Text(value.formatted()).tag(value)
                            }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("chooseCopySpeed")
                    }.padding(.vertical, 8)
                    if let end = PlaybackTimeline(timing.rows).estimatedEnd {
                        LabeledContent(localized("Estimated playing time"), value: (end / rate).shortClock)
                            .monospacedDigit()
                    }
                } header: { Text(localized("Default speed for this copy")) } footer: {
                    Text(localized("Changing the speed or timing in this copy leaves the original untouched."))
                }
            } else {
                Text(localized("Start with no marks. The original keeps its timing."))
            }
            Section {
                Button {
                    guard !saving else { return }
                    saving = true
                    Task {
                        defer { saving = false }
                        do {
                            try await book.makePracticeCopy(timing: keepTiming ? timing : nil, rate: rate)
                            done()
                        } catch { self.error = error.localizedDescription }
                    }
                } label: {
                    Label(localized("Create and open copy"), systemImage: "plus.square.on.square")
                        .frame(maxWidth: .infinity, minHeight: 32).fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.segnoFill)
                .accessibilityIdentifier("makePracticeCopy")
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            }
        }
        .disabled(saving)
        .navigationBarBackButtonHidden(saving)
        .interactiveDismissDisabled(saving)
        .navigationTitle(localized("Practice copy"))
        .navigationBarTitleDisplayMode(.inline)
        .alert(localized("Can’t create copy"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(localized("OK"), role: .cancel) {}
        } message: { Text(error ?? "") }
    }
}
