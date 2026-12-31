import SwiftUI

enum YouTubeConsent {
    static let key = "youTubePrivacyV1"
    static var granted: Bool { UserDefaults.standard.bool(forKey: key) }
}

/// Shown once before the first YouTube connection and always available in Settings.
/// Local scores and MR playback never require accepting third-party terms.
struct RightsNotice: View {
    @AppStorage(YouTubeConsent.key) private var accepted = false
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingWithdrawal = false
    @State private var withdrawn = false
    var onAccept: (() -> Void)?

    var body: some View {
        List {
            if onAccept != nil {
                Section {
                    Label(localized("Only needed for YouTube"), systemImage: "play.rectangle")
                        .font(.headline)
                    Text(localized("Your PDFs and audio files aren’t sent to YouTube. You can still use scores and local audio without agreeing."))
                }
            }
            if onAccept == nil { localFiles }
            Section(localized("YouTube and privacy")) {
                Text(localized("The search field starts with the score title. Tapping Search sends the query to YouTube. Remove any personal information first."))
                Text(localized("Segno uses YouTube web search and the YouTube API Services player. YouTube and Google may process playback requests, IP addresses and app or device information, use cookies and show ads."))
                Text(localized("Video IDs and track names are stored on this device. Turn times are saved separately with the score. Closing the video stops the sound. Segno doesn’t extract or save audio from videos."))
                Text(localized("By using YouTube features, you agree to the YouTube Terms of Service."))
                Link(localized("YouTube Terms of Service"), destination: URL(string: "https://www.youtube.com/t/terms")!)
                    .accessibilityIdentifier("youtubeTerms")
                Link(localized("Google Privacy Policy"), destination: URL(string: "https://policies.google.com/privacy?hl=ko")!)
                    .accessibilityIdentifier("googlePrivacy")
            }
            if onAccept != nil {
                Section {
                    NavigationLink(localized("Full copyright and privacy notice")) { RightsNotice() }
                        .accessibilityIdentifier("fullPrivacy")
                }
            }
            if (accepted || withdrawn) && onAccept == nil {
                Section {
                    if accepted {
                        Button(localized("Withdraw YouTube consent"), role: .destructive) {
                            confirmingWithdrawal = true
                        }.accessibilityIdentifier("revokeYouTube")
                    } else {
                        Text(localized("You withdrew your YouTube consent."))
                            .accessibilityIdentifier("youTubeWithdrawn")
                    }
                } footer: {
                    Text(localized("This closes the video and asks again next time. Remove videos from the backing track list. To clear page turns too, edit timing on the score."))
                }
            }
        }
        .navigationTitle(onAccept == nil ? localized("Copyright & Privacy") : localized("Using YouTube"))
        .navigationBarTitleDisplayMode(.inline)
        .persistentSheetActions()
        .alert(localized("Withdraw YouTube consent?"), isPresented: $confirmingWithdrawal) {
            Button(localized("Withdraw"), role: .destructive) {
                accepted = false
                withdrawn = true
            }
            Button(localized("Cancel"), role: .cancel) {}
                .keyboardShortcut(.defaultAction)
        } message: {
            Text(localized("The open video closes. Page turns saved with your scores are kept."))
        }
        .safeAreaInset(edge: .bottom) {
            if let onAccept {
                VStack(spacing: 8) {
                    Text(localized("I agree to Segno’s privacy notice and the YouTube Terms of Service."))
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button {
                        accepted = true
                        onAccept()
                    } label: {
                        Text(localized("Agree and continue")).frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("allowYouTube")
                }
                .padding(.horizontal).padding(.vertical, 10)
                .background(Color(uiColor: .systemGroupedBackground))
            }
        }
        .toolbar {
            if onAccept != nil {
                ToolbarItem(placement: .cancellationAction) {
                    Button(localized("Cancel")) { dismiss() }.accessibilityIdentifier("denyYouTube")
                }
            }
        }
    }

    @ViewBuilder private var localFiles: some View {
        Section(localized("Copyright for scores and audio")) {
            Label(localized("Segno respects creators’ copyrights."), systemImage: "music.note")
                .font(.headline)
            Text(localized("Only import scores and audio you have the right to use. Segno doesn’t sell or distribute scores or audio. Don’t copy or share material without permission, even if you bought it."))
        }
        Section(localized("What stays on your device")) {
            Text(localized("Segno leaves both the original PDF and the app’s copy unchanged. Line breaks, playing order and turn times are stored separately."))
            Text(localized("The developer doesn’t receive your scores or audio files. Copies of selected files and cover images are stored in the app’s library on this device."))
            Text(localized("Score recognition and timing calculations run on your device. Segno doesn’t send your files to the developer’s servers, use them to train models or turn on the microphone."))
            Text(localized("Deleting a score removes local marks and backing tracks. Deleting only a backing track keeps the marks. Originals in Files are untouched. Device backups follow your settings."))
        }
        Section(localized("Sync page turns with iCloud")) {
            Text(localized("Sync is optional. Enable it in Settings on each device."))
            Text(localized("iCloud syncs turn times, playing order, practice speed and a PDF fingerprint. It doesn’t include your PDF, score title, audio or YouTube links."))
            Text(localized("Deleting a score removes it only from this device. To clear synced marks, clear the timing on the score while sync is on."))
        }
    }
}
