import SwiftUI

struct PlaybackPosition: View {
    enum Style {
        case saved
        case recording(inline: Bool)
    }

    let session: BackingSession
    let pageCount: Int
    @Binding var scrub: Double?
    let style: Style
    @State private var resumeAfterScrub = false
    @State private var scrubTrack: UUID?

    var body: some View {
        Group {
            switch style {
            case .saved:
                saved
            case .recording(let inline):
                recording(inline: inline)
            }
        }
        .onChange(of: session.active?.id) { _, _ in scrub = nil; resumeAfterScrub = false; scrubTrack = nil }
        .onDisappear { scrub = nil; resumeAfterScrub = false; scrubTrack = nil }
    }

    private var saved: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                ElapsedTime(session: session, scrub: scrub)
                Spacer(minLength: 1)
                if let timing = session.screenTiming {
                    let intro = session.page == 0 && session.seconds < timing.start
                    let remaining = intro ? (timing.start - session.seconds) / session.rate :
                        timing.remaining(at: session.seconds, rate: session.rate)
                    if session.page + 1 == pageCount && !intro {
                        Text(localized("Last page")).foregroundStyle(Color.segnoCream)
                            .accessibilityIdentifier("finalScreen")
                    } else if timing.waitingForTap && !intro {
                        // A forecast alone cannot turn a manually timed screen.
                        Text(localized("Awaiting tap")).foregroundStyle(Color.segnoCream)
                            .accessibilityIdentifier("unmarkedNextTurn")
                    } else {
                        Text(intro ? localized("Starts in %1$@s", Int(ceil(remaining))) :
                                localized("%1$@s left", Int(ceil(remaining))))
                            .foregroundStyle(Color.segnoCream).accessibilityIdentifier("scoreCountdown")
                    }
                } else {
                    TrackDuration(session: session)
                }
            }.font(.caption.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.75)
            scrubber.controlSize(.small)
        }
    }

    private func recording(inline: Bool) -> some View {
        HStack(spacing: 10) {
            if inline { ElapsedTime(session: session, scrub: scrub).font(.caption) }
            // Keep the sheet height stable when a first mark supplies the scrub range.
            let available = !session.scoreOnly || session.seekLimit > 0.1
            scrubber.disabled(!available).opacity(available ? 1 : 0.35)
            if inline {
                TrackDuration(session: session).font(.caption)
                // Keep the scrubber in place when the first recorded time replaces the hint.
                if !session.usesLegacyTiming && session.canChooseLines {
                    ScreenReadout(session: session, pageCount: pageCount).frame(minWidth: 0, maxWidth: 312)
                }
            }
        }
    }

    private var scrubber: some View {
        Slider(value: Binding(get: { min(scrub ?? session.seconds, session.seekLimit) }, set: { scrub = $0 }),
               in: 0...session.seekLimit, onEditingChanged: { moving in
            if moving {
                scrubTrack = session.active?.id
                resumeAfterScrub = session.playing
                session.pause()
            } else {
                if scrubTrack == session.active?.id, let value = scrub {
                    session.seek(value)
                    if resumeAfterScrub { session.togglePlay() }
                }
                scrub = nil
                resumeAfterScrub = false
                scrubTrack = nil
            }
        })
        .tint(Color.segnoGold)
        .accessibilityLabel(localized("Playback position")).accessibilityIdentifier("mediaScrub")
    }
}

struct ScreenReadout: View {
    let session: BackingSession
    let pageCount: Int

    var body: some View {
        if let timing = session.screenTiming {
            let intro = session.seconds < timing.start && session.page == 0
            let remaining = intro ? (timing.start - session.seconds) / session.rate :
                timing.remaining(at: session.seconds, rate: session.rate)
            let length = (timing.duration / session.rate).compactSeconds
            let countdown = intro ? localized("Starts in %1$@s", Int(ceil(remaining))) : localized("%1$@s left", Int(ceil(remaining)))
            HStack(spacing: 5) {
                if session.page + 1 < pageCount || intro {
                    Text(timing.estimated ? localized("Screen ≈ %1$@", length) : localized("Screen %1$@", length))
                    Text("·").foregroundStyle(.secondary)
                    Text(remaining == 0 && timing.waitingForTap ? localized("Awaiting tap") : countdown)
                        .fontWeight(.semibold).foregroundStyle(Color.segnoGold)
                } else if session.followingSaved {
                    Text(localized("Last page")).fontWeight(.semibold).foregroundStyle(Color.segnoGold)
                }
                Spacer(minLength: 0)
                Text(localized("End ≈ %1$@", timing.scoreEnd.shortClock)).foregroundStyle(Color.segnoCream.opacity(0.82))
            }
            .font(.caption.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.77)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("screenTiming")
        } else if session.isTab {
            Text(localized("One tap on a first beat, and the file’s tempo carries on."))
                .font(.caption).lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(Color.segnoCream.opacity(0.80))
        } else if session.canChooseLines {
            HStack {
                Text(session.method == .firstLine ? localized("First line only") : localized("Manual · %1$@", session.method.title))
                    .foregroundStyle(Color.segnoGold)
                Spacer()
                if session.method == .firstLine { Text(localized("Time one line to estimate the rest")) }
                else { Text(localized("Rewind to follow your marks")) }
            }
            .font(.caption).lineLimit(1).minimumScaleFactor(0.78)
            .foregroundStyle(Color.segnoCream.opacity(0.80))
        }
    }
}

struct ElapsedTime: View {
    let session: BackingSession
    let scrub: Double?

    var body: some View {
        Text((scrub ?? session.seconds).playbackTime).monospacedDigit().foregroundStyle(Color.segnoGold)
            .accessibilityIdentifier("mediaTime")
    }
}

struct TrackDuration: View {
    let session: BackingSession

    var body: some View {
        Text(session.clockLength > 0 ? session.clockLength.playbackTime : session.scoreOnly ? localized("Score only") : localized("Unknown length"))
            .monospacedDigit().foregroundStyle(.secondary).accessibilityIdentifier("mediaDuration")
    }
}
