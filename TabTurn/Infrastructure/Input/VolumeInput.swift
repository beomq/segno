import AVFAudio
import Combine
import Foundation

private actor AudioActivation {
    func setActive(_ enabled: Bool) throws {
        let session = AVAudioSession.sharedInstance()
        if enabled { try session.setCategory(.ambient) }
        try session.setActive(enabled)
    }
}

@MainActor
final class VolumeInput: ObservableObject {
    let events = PassthroughSubject<RemoteButton, Never>()
    @Published private(set) var failed = false
    private var observation: NSKeyValueObservation?
    private let activation = AudioActivation()
    private var listening = false
    private var generation = 0

    func listen(_ enabled: Bool) {
        guard listening != enabled else { return }
        listening = enabled
        failed = false
        generation += 1
        observation?.invalidate()
        observation = nil
        Task { [self, generation] in
            guard generation == self.generation else { return }
            do {
                try await activation.setActive(enabled)
                guard enabled, generation == self.generation else { return }
                let session = AVAudioSession.sharedInstance()
                observation = session.observe(\.outputVolume, options: [.old, .new]) { [weak self, generation] _, change in
                    guard let from = change.oldValue, let to = change.newValue,
                          let button = RemoteButton.volume(from: from, to: to) else { return }
                    Task { @MainActor in
                        guard let self, self.generation == generation else { return }
                        self.events.send(button)
                    }
                }
            } catch {
                guard generation == self.generation else { return }
                failed = true
            }
        }
    }
}
