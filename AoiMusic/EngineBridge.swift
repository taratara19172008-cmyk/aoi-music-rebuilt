import Foundation
import WebKit
import SwiftUI
import Combine

@MainActor
final class EngineBridge: NSObject, ObservableObject, WKScriptMessageHandler, WKNavigationDelegate {
    static let shared = EngineBridge()
    @Published private(set) var isReady = false
    @Published private(set) var isAuthorized = false
    @Published private(set) var storefront = "cn"
    @Published private(set) var engineVersion = "unknown"
    @Published private(set) var logs: [String] = []
    @Published var latestMessage: EngineMessage?
    @Published private(set) var lastError: String?
    private(set) var musicUserToken: String?
    private(set) var webView: WKWebView?
    private var pendingPongs: [String: CheckedContinuation<Bool, Never>] = [:]
    private var updateTask: Task<Void, Never>?
    private let bridgeGeneration = UUID().uuidString
    private let cacheURL: URL
    private let session: URLSession

    private var developerToken: String { configValue("AOIDeveloperToken") }
    private var relayBase: String { configValue("AOIRelayBase") }
    private var updateURL: String { configValue("AOIEngineUpdateURL") }
    private func configValue(_ key: String) -> String {
        let value = Bundle.main.object(forInfoDictionaryKey: key) as? String ?? ""
        return value.hasPrefix("__AOI_") ? "" : value
    }

    private override init() {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        cacheURL = directory.appendingPathComponent("engine-cache.html")
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        session = URLSession(configuration: config)
        super.init()
        start()
    }

    func start() {
        guard webView == nil else { return }
        let configuration = WKWebViewConfiguration()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.userContentController.add(self, name: "aoi")
        configuration.userContentController.addUserScript(WKUserScript(source: dialogGuardScript, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.scrollView.isScrollEnabled = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.allowsBackForwardNavigationGestures = false
        webView = view
        loadEngine()
        updateTask = Task { [weak self] in await self?.fetchEngineUpdate() }
    }

    private var dialogGuardScript: String {
        #"""
        (() => {
          if (window.__aoiDialogGuardInstalled) return;
          window.__aoiDialogGuardInstalled = true;
          window.__aoiBridgeGeneration = '\(bridgeGeneration)';
          const report = (kind, detail) => {
            try { window.webkit?.messageHandlers?.aoi?.postMessage({generation:window.__aoiBridgeGeneration,type:'jsdialog',kind,detail:String(detail||'')}); } catch (_) {}
          };
          window.alert = value => { report('alert', value); };
          window.confirm = value => { report('confirm', value); return false; };
          window.prompt = value => { report('prompt', value); return null; };
          const hunt = root => {
            try {
              const selector = '[role="dialog"],dialog,[aria-modal="true"],.modal,.modal-dialog,.alert-dialog';
              root.querySelectorAll?.(selector).forEach(node => {
                if (node.dataset?.aoiGuarded) return;
                node.dataset.aoiGuarded='1';
                report('domdialog', node.getAttribute('aria-label') || node.textContent || node.className);
                node.style.setProperty('display','none','important');
                node.style.setProperty('visibility','hidden','important');
                node.style.setProperty('pointer-events','none','important');
                node.setAttribute('aria-hidden','true');
              });
            } catch (_) {}
          };
          const install = () => {
            hunt(document);
            const observer = new MutationObserver(records => records.forEach(record => record.addedNodes.forEach(node => { if(node.nodeType===1) hunt(node.parentNode||document); })));
            observer.observe(document.documentElement||document,{childList:true,subtree:true});
          };
          if(document.documentElement) install(); else document.addEventListener('DOMContentLoaded',install,{once:true});
        })();
        """#
    }

    private func loadEngine() {
        let bundled = Bundle.main.url(forResource: "engine", withExtension: "html").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? Self.fallbackHTML
        let cached = (try? String(contentsOf: cacheURL, encoding: .utf8)).flatMap { isValidEngineHTML($0) ? $0 : nil }
        let html = cached ?? bundled
        engineVersion = Self.version(in: html) ?? "unknown"
        let configured = injectConfiguration(into: html)
        webView?.loadHTMLString(configured, baseURL: URL(string: "https://music.apple.com"))
        appendLog("engine load version=\(engineVersion) source=\(cached == nil ? "bundle" : "online-cache")")
        if developerToken.isEmpty { appendLog("CONFIG ERROR: AOIDeveloperToken missing; MusicKit authorization cannot work") }
        if relayBase.isEmpty { appendLog("CONFIG WARNING: AOIRelayBase missing; relay unavailable") }
    }

    private func injectConfiguration(into html: String) -> String {
        let config: [String: Any] = ["developerToken": developerToken, "relayBase": relayBase, "storefront": "cn", "relayEnabled": AppSettings.shared.relayEnabled]
        guard let data = try? JSONSerialization.data(withJSONObject: config), let json = String(data: data, encoding: .utf8) else { return html }
        let script = "<script>window.AOI_CONFIG=Object.assign({},window.AOI_CONFIG||{},\(json));if(localStorage.getItem('aoi-relay')===null){localStorage.setItem('aoi-relay',window.AOI_CONFIG.relayEnabled===false?'0':'1');}</script>"
        return html.replacingOccurrences(of: "<!--AOI_CONFIG_INJECTION-->", with: script)
    }

    func isValidEngineHTML(_ html: String) -> Bool {
        html.contains("window.AoiEngine")
            && html.contains("AOI_CONFIG")
            && html.contains("ENGINE_VERSION")
            && html.contains("<!--AOI_CONFIG_INJECTION-->")
    }

    private func fetchEngineUpdate() async {
        guard let url = URL(string: updateURL), !updateURL.isEmpty else { appendLog("engine update skipped: AOIEngineUpdateURL not configured"); return }
        guard url.host == "raw.githubusercontent.com" else { appendLog("engine update rejected: host must be raw.githubusercontent.com"); return }
        do {
            var request = URLRequest(url: url)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 18
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode), let html = String(data: data, encoding: .utf8), isValidEngineHTML(html) else { appendLog("engine update rejected: invalid response or HTML"); return }
            let current = (try? String(contentsOf: cacheURL, encoding: .utf8)) ?? Bundle.main.url(forResource: "engine", withExtension: "html").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
            guard html != current else { appendLog("engine update: already current"); return }
            try data.write(to: cacheURL, options: .atomic)
            appendLog("engine update cached version=\(Self.version(in: html) ?? "unknown"); next launch")
        } catch { appendLog("engine update failed: \(error.localizedDescription)") }
    }

    private static func version(in html: String) -> String? {
        guard let range = html.range(of: #"ENGINE_VERSION\s*=\s*['\"]([^'\"]+)['\"]"#, options: .regularExpression) else { return nil }
        let match = String(html[range])
        guard let capture = match.range(of: #"['\"]([^'\"]+)['\"]"#, options: .regularExpression) else { return nil }
        return String(match[capture].dropFirst().dropLast())
    }

    func appendLog(_ line: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        logs.append("\(f.string(from: Date()))  \(line)")
        if logs.count > 80 { logs.removeFirst(logs.count - 80) }
    }

    func call(_ method: String, args: [Any] = []) {
        guard let data = try? JSONSerialization.data(withJSONObject: args, options: [.fragmentsAllowed]), let json = String(data: data, encoding: .utf8) else { appendLog("bridge encode failed: \(method)"); return }
        let safe = method.filter { $0.isLetter || $0.isNumber || $0 == "_" }
        guard !safe.isEmpty else { return }
        let js = "window.AoiEngine&&typeof window.AoiEngine['\(safe)']==='function'?window.AoiEngine['\(safe)'](...\(json)):null;"
        webView?.evaluateJavaScript(js) { [weak self] _, error in
            if let error { Task { @MainActor in self?.appendLog("bridge \(method): \(error.localizedDescription)") } }
        }
    }

    func authorize() { call("authorize") }
    func unauthorize() { call("unauthorize") }
    func authState() { call("authState") }
    func recoverAuth() { call("recoverAuth") }
    func playQueue(ids: [String], startIndex: Int, shuffle: Bool, targetID: String? = nil) {
        var arguments: [Any] = [ids, startIndex, shuffle]
        arguments.append(targetID.map { $0 as Any } ?? NSNull())
        call("playQueue", args: arguments)
    }
    func playStation(_ id: String) { call("playStation", args: [id]) }
    func play() { call("play") }
    func pause() { call("pause") }
    func next() { call("next") }
    func prev() { call("prev") }
    func seek(_ time: Double) { call("seek", args: [time]) }
    func jumpTo(_ index: Int) { call("jumpTo", args: [index]) }
    func setRepeat(_ mode: Int) { call("setRepeat", args: [mode]) }
    func setShuffle(_ value: Bool) { call("setShuffle", args: [value]) }
    func notifyForeground(_ active: Bool) { call("foreground", args: [active]) }

    func ensureAlive() async -> Bool {
        guard isReady else { return false }
        let nonce = UUID().uuidString
        return await withCheckedContinuation { continuation in
            pendingPongs[nonce] = continuation
            call("healthCheck", args: [nonce])
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self, let pending = self.pendingPongs.removeValue(forKey: nonce) else { return }
                self.appendLog("healthCheck timeout nonce=\(nonce)")
                pending.resume(returning: false)
            }
        }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "aoi", let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        let receivedGeneration = body["generation"] as? String ?? ""
        guard receivedGeneration == bridgeGeneration else {
            appendLog("stale bridge generation dropped type=\(type)")
            return
        }
        let payload = body.reduce(into: [String: AnyCodable]()) { if $1.key != "type" { $0[$1.key] = AnyCodable($1.value) } }
        latestMessage = EngineMessage(type: type, payload: payload)
        switch type {
        case "boot", "ready":
            if type == "ready" { isReady = true }
            if let version = body["version"] as? String { engineVersion = version }
            appendLog("engine \(type) version=\(engineVersion)")
        case "auth":
            isAuthorized = body["isAuthorized"] as? Bool ?? isAuthorized
            storefront = body["storefront"] as? String ?? storefront
            musicUserToken = body["musicUserToken"] as? String
            APIClient.shared.setMusicUserToken(musicUserToken)
            appendLog("auth authorized=\(isAuthorized) storefront=\(storefront) mut=\(body["mut"] as? Bool ?? false)")
        case "pong":
            if let nonce = body["nonce"] as? String, let waiter = pendingPongs.removeValue(forKey: nonce) { waiter.resume(returning: body["ready"] as? Bool == true) }
        case "error":
            lastError = body["message"] as? String ?? "Unknown engine error"
            appendLog("engine error: \(lastError ?? "")")
        case "log": appendLog(body["message"] as? String ?? body["text"] as? String ?? "engine log")
        case "domdialog", "jsdialog": appendLog("dialog intercepted \(type): \(body["detail"] as? String ?? body["message"] as? String ?? "")")
        case "previewHealed": appendLog("previewHealed song=\(body["songId"] ?? "?") duration=\(body["duration"] ?? "?")")
        case "previewExhausted": appendLog("legacy previewExhausted received; no fallback action")
        case "foreground": appendLog("engine foreground active=\(body["active"] ?? false) epoch=\(body["epoch"] ?? "?")")
        default: break
        }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { appendLog("engine page loaded") }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { appendLog("engine navigation failed: \(error.localizedDescription)") }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { appendLog("engine provisional navigation failed: \(error.localizedDescription)") }

    static let fallbackHTML = "<!doctype html><html><body><script>window.AoiEngine={ENGINE_VERSION:'fallback'};window.webkit.messageHandlers.aoi.postMessage({generation:window.__aoiBridgeGeneration||'',type:'error',message:'engine.html missing'});</script></body></html>"
}

struct HiddenEngineHost: UIViewRepresentable {
    @ObservedObject var bridge: EngineBridge
    func makeUIView(context: Context) -> WKWebView {
        bridge.start()
        let view = bridge.webView!
        view.isUserInteractionEnabled = false
        view.alpha = 1
        return view
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
