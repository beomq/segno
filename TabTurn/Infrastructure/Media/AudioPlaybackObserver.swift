import AVFoundation

@MainActor
enum AudioPlaybackObserver {
    static func observe(_ player: AVPlayer, onChange: () -> Bool) async {
        let (events, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let interval = CMTime(value: 48, timescale: 600)
        let clock = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { _ in
            signal.yield(())
        }
        var observations = [
            player.observe(\.timeControlStatus, options: [.initial, .new]) { _, _ in signal.yield(()) },
            player.observe(\.status) { _, _ in signal.yield(()) }
        ]
        if let item = player.currentItem {
            observations.append(item.observe(\.status) { _, _ in signal.yield(()) })
            observations.append(item.observe(\.duration) { _, _ in signal.yield(()) })
        }
        defer {
            signal.finish()
            player.removeTimeObserver(clock)
            observations.forEach { $0.invalidate() }
        }
        for await _ in events {
            guard !Task.isCancelled, onChange() else { break }
        }
    }
}
