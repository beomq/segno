import SwiftUI

struct ScoreDisplay: Codable, Equatable {
    var fixed = false
    var options = LayoutOptions()

    static func load(_ score: SavedScore) -> Self {
        if let data = UserDefaults.standard.data(forKey: "display.\(score.id)"),
           let saved = try? JSONDecoder().decode(Self.self, from: data),
           (0...6).contains(saved.options.rowLimit), (0...2).contains(saved.options.overlap),
           (40...100).contains(saved.options.percent), [8,16,24].contains(saved.options.gap) {
            return saved
        }
        return Self(fixed: score.arrangement == nil && score.rowSlices == nil)
    }

    func store(_ id: UUID) {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "display.\(id)")
    }

    static func applyImportDefault(to score: SavedScore) {
        let limit = UserDefaults.standard.integer(forKey: "importRowLimit")
        guard (1...5).contains(limit), score.arrangement != nil || score.rowSlices != nil else { return }
        var display = Self()
        display.options.rowLimit = limit
        display.store(score.id)
    }
}

struct DisplayPanel: View {
    @Bindable var book: Repertoire
    let page: MusicPage
    let isFull: Bool
    let close: (Bool) -> Void
    let exitFull: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(localized("Score layout")).font(.headline)
                Spacer()
                if isFull {
                    if book.hasBacking {
                        let playing = book.backing?.playing == true
                        Button {
                            book.backing?.togglePlay()
                            close(true)
                        } label: {
                            Image(systemName: playing ? "pause.fill" : "play.fill").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(playing ? localized("Pause") : localized("Start playing"))
                        .accessibilityIdentifier("fullPlay")
                        .disabled(page.isOversized)
                    }
                    Button(localized("Exit full screen"), systemImage: "arrow.down.right.and.arrow.up.left", action: exitFull)
                        .accessibilityIdentifier("exitFull")
                }
            }.frame(minHeight: 36)
            Divider()
            ViewThatFits(in: .vertical) {
                controls.fixedSize(horizontal: false, vertical: true)
                ScrollView { controls }
            }
            Divider()
            HStack {
                Button(localized("Defaults")) {
                    if !book.hasBacking { book.changeMode(fixed: false) }
                    book.display.options = LayoutOptions()
                }
                .accessibilityIdentifier("resetLayout")
                .disabled(book.backing?.usesLegacyTiming == true)
                Spacer()
                Button(localized("Cancel")) { close(false) }.accessibilityIdentifier("cancelLayout")
                    .padding(.horizontal, 8)
                Button(localized("Apply")) { close(true) }.buttonStyle(.borderedProminent).tint(Color.segnoFill)
                    .accessibilityIdentifier("applyLayout")
            }.frame(minHeight: 44)
        }
        .font(.subheadline.weight(.medium))
        .padding(.horizontal, 16).padding(.vertical, 10)
        .frame(maxWidth: 364)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
        .shadow(color: .black.opacity(0.18), radius: 16, y: 4)
        .padding(10)
        .accessibilityAction(.escape) { close(false) }
    }

    @ViewBuilder private var controls: some View {
        VStack(spacing: 4) {
            if !book.hasBacking {
                HStack {
                    choice(localized("Fit to screen"), book.useRows && book.display.options.rowLimit == 0, "autoLayout") {
                        book.changeMode(fixed: false)
                        book.display.options.rowLimit = 0
                        book.display.options.percent = 100
                    }
                    choice(localized("Previous layout"), !book.useRows, "fixedLayout") { book.changeMode(fixed: true) }
                }
            }
            if let tune = book.tune, let part = book.selection?.tab { parts(of: tune, part) }
            if book.useRows {
                line(localized("Lines shown")) {
                    ForEach(0...5, id: \.self) { n in
                        choice(n == 0 ? localized("Auto") : "\(n)", book.display.options.rowLimit == n, "rowLimit.\(n)") {
                            book.display.options.rowLimit = n
                        }
                    }
                }
                line(localized("Score size")) {
                    Button { book.display.options.percent -= 5 } label: {
                        Image(systemName: "minus.circle").frame(width: 44, height: 42)
                    }.disabled(book.display.options.percent <= 40).accessibilityLabel(localized("Zoom out"))
                    Text("\(book.display.options.percent)%").monospacedDigit().frame(maxWidth: .infinity)
                    Button { book.display.options.percent += 5 } label: {
                        Image(systemName: "plus.circle").frame(width: 44, height: 42)
                    }.disabled(book.display.options.percent >= 100).accessibilityLabel(localized("Zoom in"))
                }
                line(localized("Keep lines")) {
                    ForEach(0...2, id: \.self) { n in
                        choice(n == 0 ? localized("None") : n == 1 ? localized("1 line") : localized("%1$@ lines", n), book.display.options.overlap == n, "overlap.\(n)") {
                            book.display.options.overlap = n
                        }
                    }
                }
                if page.tab == nil {
                    line(localized("Line spacing")) {
                        ForEach([8, 16, 24], id: \.self) { n in
                            choice(n == 8 ? localized("Tight") : n == 16 ? localized("Normal") : localized("Wide"), book.display.options.gap == n, "gap.\(n)") {
                                book.display.options.gap = n
                            }
                        }
                    }
                }
                Text(localized("Lines shown · %1$@ · Actual size %2$@%%", page.tab?.rows.count ?? page.visibleEnd - page.visibleStart,
                               Int((page.widthFraction * (page.tab == nil ? 100 : CGFloat(book.display.options.percent))).rounded())))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            } else {
                Text(book.hasBacking ? localized("This score’s turn times use the previous layout.") : localized("The saved page layout is in use. Choose Fit to screen to adjust the line count and size."))
                    .font(.footnote).foregroundStyle(.secondary).padding(.vertical, 8)
            }
        }
    }

    /// The part that is played, and the part whose words stand over it.
    @ViewBuilder private func parts(of tune: TabTune, _ part: TabPart) -> some View {
        let playable = tune.tracks.indices.filter { tune.tracks[$0].isPlayable }, singing = tune.tracks.indices.filter { tune.tracks[$0].syllables > 0 }
        if playable.count > 1 {
            line(localized("Part")) {
                Picker(localized("Part"), selection: Binding(get: { part.track }, set: { book.play(TabPart(track: $0, words: tune.singer(for: $0))) })) {
                    ForEach(playable, id: \.self) { Text(tune.partName($0)).tag($0) }
                }.frame(maxWidth: .infinity).accessibilityIdentifier("tabPart")
            }
        }
        if !singing.isEmpty {
            line(localized("Lyrics")) {
                Picker(localized("Lyrics"), selection: Binding(get: { part.words }, set: { book.play(TabPart(track: part.track, words: $0)) })) {
                    Text(localized("None")).tag(Int?.none)
                    ForEach(singing, id: \.self) { Text(tune.partName($0)).tag(Int?.some($0)) }
                }.frame(maxWidth: .infinity).accessibilityIdentifier("tabWords")
            }
        }
    }

    private func line<Content: View>(_ title: String, @ViewBuilder choices: () -> Content) -> some View {
        HStack(spacing: 2) {
            Text(title).frame(width: 68, alignment: .leading).lineLimit(1).minimumScaleFactor(0.8)
            choices()
        }
    }

    private func choice(_ title: String, _ selected: Bool, _ id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).lineLimit(1).minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, minHeight: 36)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background(selected ? Color.segnoFill : Color.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }.accessibilityIdentifier(id).accessibilityAddTraits(selected ? .isSelected : [])
    }
}
