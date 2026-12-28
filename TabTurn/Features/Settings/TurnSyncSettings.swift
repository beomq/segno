import SwiftUI

struct TurnSyncEvents: ViewModifier {
    let book: Repertoire
    let preview: Bool
    let editing: Bool
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        if preview {
            content
        } else {
            content
                .onChange(of: phase) { _, new in
                    if new == .active { book.sync.request(book, refresh: true) }
                    // The app may be ended from here without another word.
                    else { book.rememberPlace() }
                }
                .onChange(of: book.operation) { _, new in
                    if new == nil { book.sync.request(book) }
                }
                .onChange(of: book.selection?.id) { _, id in
                    book.sync.request(book, scoreID: id)
                }
                .onChange(of: book.backing?.scoreTiming?.revision) {
                    if let id = book.selection?.id { book.sync.request(book, scoreID: id) }
                }
                .onChange(of: editing, initial: true) {
                    book.editingPlayback = editing
                    if !editing && !book.sync.deferred.isEmpty { book.sync.request(book) }
                }
                .onChange(of: book.editor?.id) { _, id in
                    if id == nil { book.sync.request(book) }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSUbiquitousKeyValueStore.didChangeExternallyNotification)) { event in
                    let reason = event.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
                    book.sync.externalChange(reason, for: book)
                }
                .onReceive(NotificationCenter.default.publisher(for: .NSUbiquityIdentityDidChange)) { _ in
                    book.sync.request(book, refresh: true)
                }
        }
    }
}

/// Keep normal playback quiet. Surface conflicts and missing practice copies
/// in the library, where it's safe to compare or restore scores.
struct SyncAttentionLink: View {
    let book: Repertoire

    var body: some View {
        let sync = book.sync
        let review = sync.issue != nil || !sync.conflicts.isEmpty
        if (sync.enabled || sync.issue == .wrongAccount) && (review || !sync.copies.isEmpty) {
            NavigationLink {
                TurnSyncSettings(book: book)
            } label: {
                HStack {
                    Label(review ? localized("Review iCloud changes") : localized("Get practice copies (%1$@)", sync.copies.count),
                          systemImage: review ? "exclamationmark.icloud" : "icloud.and.arrow.down")
                    Spacer()
                    Image(systemName: "chevron.forward").font(.footnote).accessibilityHidden(true)
                }.font(.subheadline.weight(.medium))
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
            .padding(.horizontal, 20)
            .accessibilityIdentifier("reviewSync")
        }
    }
}

struct TurnSyncSettings: View {
    let book: Repertoire
    private var sync: TurnSync { book.sync }

    var body: some View {
        Form {
            Section {
                Toggle(localized("Sync page turns with iCloud"), isOn: Binding(
                    get: { sync.enabled }, set: { sync.setEnabled($0, for: book) }
                )).accessibilityIdentifier("syncEnabled")
            } footer: {
                Text(localized("Use the same Apple Account and enable sync on both devices. Import the same PDF once on each. Turns adapt to the lines that fit on your screen."))
            }
            if sync.enabled || sync.issue != nil {
                Section {
                    if !sync.duplicates.isEmpty {
                        Label(localized("Choose which copy to sync below."), systemImage: "doc.on.doc")
                    } else if let issue = sync.issue {
                        Label(issue.message, systemImage: "exclamationmark.triangle")
                            .accessibilityIdentifier("syncIssue")
                    } else if sync.busy {
                        HStack { ProgressView(); Text(localized("Checking page turns…")) }
                    } else if !sync.deferred.isEmpty {
                        Text(localized("To load pending changes, return to Scores and reopen the score."))
                    } else if sync.checked && sync.conflicts.isEmpty {
                        Label(localized("Checked on this device"), systemImage: "checkmark.circle")
                            .accessibilityIdentifier("syncChecked")
                    }
                    if sync.enabled {
                        Button { sync.request(book, refresh: true) } label: {
                            Label(localized("Check again"), systemImage: "arrow.clockwise")
                        }.disabled(sync.busy).accessibilityIdentifier("syncRefresh")
                    }
                } footer: {
                    Text(localized("Changes can take time to appear. You can keep playing offline."))
                }
            }
            ForEach(sync.duplicates.keys.sorted(by: { $0.name < $1.name }), id: \.self) { key in
                Section {
                    let group = book.scores.filter { sync.duplicates[key]?.contains($0.id) == true }
                    let candidates = book.shelf.favoritesFirst(group)
                    ForEach(Array(candidates.enumerated()), id: \.element.id) { index, score in
                        candidate(score, number: index + 1)
                    }
                } header: {
                    Text(localized("Choose the main score"))
                } footer: {
                    Text(localized("The same PDF appears more than once. Tap the score to match on both devices. Other timings stay in separate copies."))
                }
            }
            if !sync.conflicts.isEmpty {
                Section {
                    ForEach(book.scores.filter { sync.conflicts.contains($0.id) }) { score in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(score.title).font(.headline)
                            Button(localized("Keep both versions")) {
                                Task { await sync.keepBoth(score, book: book) }
                            }.disabled(sync.busy || book.selection?.id == score.id || !book.acceptsTurns(for: score))
                        }
                    }
                } header: {
                    Text(localized("Edited on two devices"))
                } footer: {
                    Text(localized("Close the score before resolving a conflict. This device keeps its timing on the original. Any marks from iCloud move to a separate copy."))
                }
            }
            if !sync.copies.isEmpty {
                Section {
                    Button {
                        Task { await sync.downloadCopies(for: book) }
                    } label: {
                        Label(localized("Get practice copies (%1$@)", sync.copies.count), systemImage: "icloud.and.arrow.down")
                    }.disabled(sync.busy || book.loading).accessibilityIdentifier("syncCopies")
                } footer: {
                    Text(localized("Copies use the PDF already on this device. You can practice at another speed without changing the original timing."))
                }
            }
            Section {
                Text(localized("iCloud syncs turn times, playing order, practice speed and a PDF fingerprint. It doesn’t include your PDF, score title, audio or YouTube links."))
                Text(localized("Deleting a score removes it only from this device. To clear synced marks, clear the timing on the score while sync is on."))
            } header: {
                Text(localized("Copyright & Privacy"))
            }
        }
        .navigationTitle(localized("Sync page turns with iCloud"))
        .navigationBarTitleDisplayMode(.inline)
        .persistentSheetActions()
    }

    private func candidate(_ score: SavedScore, number: Int) -> some View {
        let current = book.selection?.id == score.id
        let recent = book.selection == nil && book.shelf.recent.first == score.id
        let mark = sync.lastMark[score.id].map { localized("Last mark · %1$@", $0.playbackTime) }
            ?? localized("No marks on this device")
        return Button {
            Task { await sync.useAsOriginal(score.id, book: book) }
        } label: {
            HStack(spacing: 12) {
                Text(verbatim: String(number)).font(.subheadline.bold().monospacedDigit())
                    .frame(width: 30, height: 30).background(Color.accentColor.opacity(0.1), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(score.title).font(.body.weight(.medium))
                    if current || recent {
                        Text(current ? localized("Current score") : localized("Last opened"))
                            .font(.caption.bold()).foregroundStyle(Color.accentColor)
                    }
                    Text(mark).font(.caption).foregroundStyle(Color.secondary)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .disabled(sync.busy || book.loading)
        .accessibilityIdentifier("primary.\(score.id)")
    }

}

private extension TurnSyncError {
    var message: String {
        switch self {
        case .wrongAccount: localized("Your Apple Account changed. Turn sync on again to use the new account.")
        case .unavailable: localized("Check your Apple Account and iCloud Drive in Settings. Your marks are safe on this device.")
        case .quota: localized("Segno’s iCloud sync storage is full. New marks are still saved on this device.")
        case .inconsistent: localized("Check for duplicate scores, different playing orders or older marks. Your local version was kept.")
        case .changed, .invalid: localized("Some marks couldn’t sync. Your saved timing is unchanged. Check again after reopening the score.")
        }
    }
}
