import UIKit
import WebKit

/// Records the microphone from inside the keyboard, so dictation starts in place without opening the Glosay app.
/// iOS gives keyboard extensions no microphone of their own, but a web view inside the keyboard can use the
/// browser's microphone API (the approach other dictation keyboards on the App Store use). Audio arrives here
/// as 16 kHz mono samples. This is not an official API: if it fails on a phone, the keyboard falls back to
/// the Glosay app's background session.
final class WebMic: NSObject, WKScriptMessageHandler, WKUIDelegate, WKNavigationDelegate {
    enum State { case idle, starting, recording, failed }

    private(set) var state = State.idle
    private var web: WKWebView?
    private var startTimer: Timer?
    private var loaded = false
    private var pendingStart = false

    /// 16 kHz samples, appended on the main thread.
    var onSamples: (([Int16], Double) -> Void)?
    var onStarted: (() -> Void)?
    var onFailed: ((String) -> Void)?

    /// Loads the page early (microphone still off), so starting is quick.
    func prepare(in host: UIView) {
        guard web == nil else { return }
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.add(WeakHandler(self), name: "mic")
        let w = WKWebView(frame: CGRect(x: 0, y: 0, width: 2, height: 2), configuration: config)
        w.isUserInteractionEnabled = false
        w.alpha = 0.01
        w.uiDelegate = self
        w.navigationDelegate = self
        host.addSubview(w)
        // A secure origin is required for the microphone API.
        w.loadHTMLString(Self.page, baseURL: URL(string: "https://keyboard.glos.app/"))
        web = w
    }

    func start() {
        guard let web, state != .recording, state != .starting else { return }
        state = .starting
        if loaded { web.evaluateJavaScript("start()", completionHandler: nil) } else { pendingStart = true }
        startTimer?.invalidate()
        // Not started in time (page load included): treat as unavailable on this phone.
        startTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { [weak self] _ in
            guard let self, self.state == .starting else { return }
            self.fail("timeout")
        }
    }

    func stop() {
        startTimer?.invalidate()
        pendingStart = false
        web?.evaluateJavaScript("stop()", completionHandler: nil)
        if state != .failed { state = .idle }
    }

    func tearDown() {
        stop()
        web?.configuration.userContentController.removeScriptMessageHandler(forName: "mic")
        web?.removeFromSuperview()
        web = nil
        loaded = false
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
        if pendingStart, state == .starting {
            pendingStart = false
            webView.evaluateJavaScript("start()", completionHandler: nil)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if state == .starting { fail("load") }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        loaded = false
        if state == .starting || state == .recording { fail("terminated") }
        webView.reload()
    }

    private func fail(_ why: String) {
        startTimer?.invalidate()
        web?.evaluateJavaScript("stop()", completionHandler: nil)
        state = .failed
        onFailed?(why)
    }

    // MARK: WKScriptMessageHandler

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let t = body["t"] as? String else { return }
        switch t {
        case "ok":
            guard state == .starting else { return }
            startTimer?.invalidate()
            state = .recording
            onStarted?()
        case "a":
            guard state == .recording, let b64 = body["d"] as? String, let data = Data(base64Encoded: b64) else { return }
            let peak = (body["p"] as? Double) ?? 0
            var samples = [Int16](repeating: 0, count: data.count / 2)
            _ = samples.withUnsafeMutableBytes { data.copyBytes(to: $0) }
            onSamples?(samples, peak)
        case "err":
            if state == .starting || state == .recording { fail(body["m"] as? String ?? "error") }
        default: break
        }
    }

    // MARK: WKUIDelegate: the person asked for the microphone by tapping it, so the page may use it.

    @available(iOS 15.0, *)
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(type == .microphone ? .grant : .deny)
    }

    /// The page: captures, converts to 16 kHz 16-bit mono and posts chunks of about 0.1 s.
    static let page = """
    <!doctype html><html><body><script>
    let ctx = null, stream = null, src = null, proc = null;
    function post(o) { window.webkit.messageHandlers.mic.postMessage(o); }
    async function start() {
      try {
        stream = await navigator.mediaDevices.getUserMedia({ audio: { channelCount: 1, echoCancellation: false, noiseSuppression: true, autoGainControl: true } });
        ctx = new (window.AudioContext || window.webkitAudioContext)();
        await ctx.resume();
        src = ctx.createMediaStreamSource(stream);
        proc = ctx.createScriptProcessor(2048, 1, 1);
        const ratio = ctx.sampleRate / 16000;
        let carry = [];
        proc.onaudioprocess = (e) => {
          const input = e.inputBuffer.getChannelData(0);
          const all = carry.length ? Float32Array.from([...carry, ...input]) : input;
          const n = Math.floor(all.length / ratio);
          const out = new Int16Array(n);
          let peak = 0;
          for (let i = 0; i < n; i++) {
            const a = Math.floor(i * ratio), b = Math.min(all.length, Math.floor((i + 1) * ratio));
            let sum = 0; for (let j = a; j < b; j++) sum += all[j];
            let v = sum / Math.max(1, b - a);
            v = Math.max(-1, Math.min(1, v));
            if (Math.abs(v) > peak) peak = Math.abs(v);
            out[i] = v < 0 ? v * 0x8000 : v * 0x7fff;
          }
          carry = Array.from(all.subarray(Math.floor(n * ratio)));
          let bin = ""; const bytes = new Uint8Array(out.buffer);
          for (let i = 0; i < bytes.length; i += 0x8000) bin += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
          post({ t: "a", d: btoa(bin), p: peak });
        };
        src.connect(proc);
        proc.connect(ctx.destination);
        post({ t: "ok" });
      } catch (e) {
        stop();
        post({ t: "err", m: String(e && e.name || e) });
      }
    }
    function stop() {
      try { if (proc) { proc.onaudioprocess = null; proc.disconnect(); } } catch (e) {}
      try { if (src) src.disconnect(); } catch (e) {}
      try { if (stream) stream.getTracks().forEach(t => t.stop()); } catch (e) {}
      try { if (ctx) ctx.close(); } catch (e) {}
      ctx = null; stream = null; src = null; proc = null;
    }
    </script></body></html>
    """
}

/// Avoids the retain cycle between the web view's content controller and its message handler.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(c, didReceive: message)
    }
}
