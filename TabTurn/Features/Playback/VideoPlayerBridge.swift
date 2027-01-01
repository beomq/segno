import SwiftUI
import WebKit

@MainActor @Observable
final class VideoPlayerBridge {
    private final class Receiver: NSObject, WKScriptMessageHandler {
        weak var bridge: VideoPlayerBridge?

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, let data = message.body as? [String: Any] else { return }
            bridge?.receive(data)
        }
    }

    let web: WKWebView
    private weak var session: BackingSession?
    private(set) var ready = false
    private(set) var failed = false
    private var timeout: Task<Void, Never>?
    private var revision = 0
    private var pendingTarget: Double?

    static let samplingScript = """
    var timer, seekTarget = null, samplingStopped = false;
    function stopSampling() {
      samplingStopped = true;
      clearTimeout(timer);
    }
    function scheduleSample() {
      clearTimeout(timer);
      if (!samplingStopped) timer = setTimeout(sample, 100);
    }
    function watchSeek(target) {
      seekTarget = target;
      scheduleSample();
    }
    function sample() {
      clearTimeout(timer);
      if (samplingStopped || !player || !player.getPlayerState) return;
      const state = player.getPlayerState(), time = player.getCurrentTime() || 0;
      if (seekTarget !== null && Math.abs(time - seekTarget) <= 1) seekTarget = null;
      if (state === 1 || seekTarget !== null) scheduleSample();
      post({state, time, length: player.getDuration() || 0,
            rate: player.getPlaybackRate() || 1, rates: player.getAvailablePlaybackRates() || []});
    }
    """

    init(id: String, session: BackingSession) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.allowsInlineMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = false
        config.mediaTypesRequiringUserActionForPlayback = []
        web = WKWebView(frame: .zero, configuration: config)
        self.session = session
        web.scrollView.isScrollEnabled = false
        let receiver = Receiver()
        receiver.bridge = self
        web.configuration.userContentController.add(receiver, name: "playback")
        let origin = "https://" + (Bundle.main.bundleIdentifier ?? "com.beomq.tabturn").lowercased()
        // Only the validated eleven-character ID is interpolated, never the pasted URL.
        let html = """
        <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <style>html,body,#player{margin:0;width:100%;height:100%;background:black;border:none}</style>
        <div id="player"></div><script>
        var player, revision=0;
        function post(data) { data.revision=revision; window.webkit.messageHandlers.playback.postMessage(data); }
        \(Self.samplingScript)
        function onYouTubeIframeAPIReady() {
          player=new YT.Player('player',{videoId:'\(id)',width:'100%',height:'100%',
            playerVars:{playsinline:1,origin:'\(origin)'},events:{
              onReady:sample, onStateChange:sample, onPlaybackRateChange:sample,
              onAutoplayBlocked:()=>post({blocked:true}),
              onError:e=>post({error:e.data})}});
        }
        </script><script src="https://www.youtube.com/iframe_api" onerror="post({error:-1})"></script>
        """
        web.loadHTMLString(html, baseURL: URL(string: origin))
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            self?.fail(localized("YouTube isn’t responding. Check your connection and try again. Your marks are safe."))
        }
    }

    func receive(_ data: [String: Any]) {
        guard !failed, let session, session.video === self, data["revision"] as? Int == revision else { return }
        if data["blocked"] as? Bool == true {
            session.pause()
            session.message = localized("Tap Play inside the YouTube video to start.")
            return
        }
        if let error = data["error"] as? Int {
            fail(error == -1 ? localized("Couldn’t connect to YouTube. Check your internet connection and try again.")
                : localized("This video can’t play in the app (%1$@). Choose a different video or audio file. Your marks are safe.", error))
            return
        }
        guard let time = data["time"] as? Double, let length = data["length"] as? Double,
              let state = data["state"] as? Int, time.isFinite, time >= 0, time < 1_000_000_000,
              length.isFinite, length >= 0, length < 1_000_000_000 else { return }
        let first = !ready
        if first {
            timeout?.cancel()
            ready = true
        }
        let savedRate = session.rate
        session.updateRates(data["rates"] as? [Double] ?? [], current: data["rate"] as? Double ?? 1)
        if first {
            session.update(time: session.seconds, length: length, running: false)
            seek(to: session.seconds)
            session.changeRate(savedRate)
            send("pauseVideo()")
            session.videoIsReady()
            return
        }
        if let target = pendingTarget {
            guard abs(time - target) <= 1 else { return }
            pendingTarget = nil
            timeout?.cancel()
        }
        session.update(time: time, length: length, running: state == 1)
    }

    func send(_ command: String) {
        guard ready, let session, session.video === self else { return }
        revision += 1
        let sent = revision
        web.evaluateJavaScript("revision=\(sent);player." + command + ";scheduleSample();void 0") { [weak self] _, error in
            guard let self, self.revision == sent, error != nil else { return }
            self.fail(localized("Couldn’t control the video. Reconnect or choose another video."))
        }
    }

    func seek(to time: Double) {
        guard ready else { return } // The first ready event restores session.seconds.
        pendingTarget = time
        timeout?.cancel()
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            guard let self, self.pendingTarget != nil else { return }
            self.fail(localized("Couldn’t reach that point in the video. Reconnect or choose another video."))
        }
        send("seekTo(\(time),true);watchSeek(\(time))")
    }

    private func fail(_ text: String) {
        guard !failed, let session, session.video === self else { return }
        timeout?.cancel()
        failed = true
        session.pause()
        ready = false
        web.stopLoading()
        web.evaluateJavaScript("if (typeof stopSampling === 'function') stopSampling();void 0", completionHandler: nil)
        web.pauseAllMediaPlayback(completionHandler: nil)
        session.updateRates([], current: session.rate)
        session.message = text
    }

    func close() {
        timeout?.cancel()
        timeout = nil
        ready = false
        pendingTarget = nil
        session = nil
        web.evaluateJavaScript("stopSampling();if(player && player.destroy){player.destroy();}void 0",
                               completionHandler: nil)
        web.configuration.userContentController.removeScriptMessageHandler(forName: "playback")
        web.stopLoading()
        web.loadHTMLString("", baseURL: nil)
    }
}

struct EmbeddedVideo: UIViewRepresentable {
    let bridge: VideoPlayerBridge
    func makeUIView(context: Context) -> WKWebView { bridge.web }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
