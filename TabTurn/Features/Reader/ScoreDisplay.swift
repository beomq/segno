import SwiftUI

struct ScoreDisplay: Codable, Equatable {
    var fixed = false
    var options = LayoutOptions()
    /// Let the paper flow upward while the score plays, instead of turning screens.
    var flow = false

    init(fixed: Bool = false, options: LayoutOptions = LayoutOptions()) {
        self.fixed = fixed
        self.options = options
    }

    /// Layouts saved before flowing paper have no such key. They must keep their size and rows.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        fixed = try values.decode(Bool.self, forKey: .fixed)
        options = try values.decode(LayoutOptions.self, forKey: .options)
        flow = try values.decodeIfPresent(Bool.self, forKey: .flow) ?? false
    }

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
    /// Rows per screen and kept rows only describe turned pages. They stay in place, dimmed,
    /// so the panel keeps its height and the button just tapped does not move away.
    private var flowing: Bool { book.flowStarts != nil }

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
                    book.display.flow = false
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
            if book.useRows {
                line(localized("While playing")) {
                    choice(localized("Turn pages"), !book.display.flow, "flow.off") { book.display.flow = false }
                    choice(localized("Flow upward"), book.display.flow, "flow.on") { book.display.flow = true }
                }
                line(localized("Lines shown")) {
                    ForEach(0...5, id: \.self) { n in
                        choice(n == 0 ? localized("Auto") : "\(n)", book.display.options.rowLimit == n, "rowLimit.\(n)") {
                            book.display.options.rowLimit = n
                        }
                    }
                }
                .disabled(flowing).opacity(flowing ? 0.35 : 1)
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
                .disabled(flowing).opacity(flowing ? 0.35 : 1)
                line(localized("Line spacing")) {
                    ForEach([8, 16, 24], id: \.self) { n in
                        choice(n == 8 ? localized("Tight") : n == 16 ? localized("Normal") : localized("Wide"), book.display.options.gap == n, "gap.\(n)") {
                            book.display.options.gap = n
                        }
                    }
                }
                if book.display.flow && !flowing {
                    Text(localized("Mark your turns once in Timing, and the score will flow from then on."))
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("flowNeedsTimes")
                } else {
                    Text(localized("Lines shown · %1$@ · Actual size %2$@%%", page.visibleEnd - page.visibleStart, Int((page.widthFraction * 100).rounded())))
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        .opacity(flowing ? 0 : 1).accessibilityHidden(flowing)
                }
            } else {
                Text(book.hasBacking ? localized("This score’s turn times use the previous layout.") : localized("The saved page layout is in use. Choose Fit to screen to adjust the line count and size."))
                    .font(.footnote).foregroundStyle(.secondary).padding(.vertical, 8)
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
