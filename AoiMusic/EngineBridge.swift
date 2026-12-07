import Foundation
import WebKit
import SwiftUI
import Combine
import UIKit

@MainActor
final class EngineBridge: NSObject, ObservableObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
    static let shared = EngineBridge()

    @Published private(set) var isReady = false
    @Published private(set) var isAuthorized = false
    @Published private(set) var storefront = "cn"
    @Published private(set) var engineVersion = "unknown"
    @Published private(set) var logs: [String] = []
    @Published var latestMessage: EngineMessage?
    @Published private(set) var lastError: String?
    @Published private(set) var initializationStage = "idle"
    @Published private(set) var initializationDetail = ""

    private(set) var musicUserToken: String?
    private(set) var webView: WKWebView?
    private var pendingPongs: [String: CheckedContinuation<Bool, Never>] = [:]
    private var updateTask: Task<Void, Never>?
    private weak var hostContainer: EngineHostContainer?
    private var authorizationPopup: WKWebView?
    private var authorizationInProgress = false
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
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.userContentController.add(self, name: "aoi")
        configuration.userContentController.addUserScript(WKUserScript(source: dialogGuardScript, injectionTime: .atDocumentStart, forMainFrameOnly: false))

        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.scrollView.isScrollEnabled = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.allowsBackForwardNavigationGestures = false
        webView = view
        initializationStage = "waitingForScript"
        loadEngine()
        updateTask = Task { [weak self] in await self?.fetchEngineUpdate() }
    }

    private var dialogGuardScript: String {
        #"""
        (() => {
          if (window.__aoiDialogGuardInstalled) return;
          window.__aoiDialogGuardInstalled = true;
          window.__aoiBridgeGeneration = '\#(bridgeGeneration)';
          const report = (kind, detail) => {
            try { window.webkit?.messageHandlers?.aoi?.postMessage({generation:window.__aoiBridgeGeneration,type:'jsdialog',kind,detail:String(detail||'')}); } catch (_) {}
          };

          // Interpose on the MediaSession API at documentStart, before the
          // external MusicKit script can advertise seekbackward/seekforward/
          // seekto actions to WebKit's Lock Screen media session.
          const mediaSessionGuard = window.__aoiMediaSessionGuard = window.__aoiMediaSessionGuard || {
            installed:false, source:'WKUserScript@documentStart', installAttempts:0,
            installError:'', blockedAttempts:{}, actions:{}, reportFailures:0
          };
          const reportMediaSessionGuard = detail => {
            try {
              window.webkit?.messageHandlers?.aoi?.postMessage({generation:window.__aoiBridgeGeneration,type:'mediaSessionGuardLog',message:'MediaSession guard '+String(detail)});
            } catch (_) { mediaSessionGuard.reportFailures = (mediaSessionGuard.reportFailures||0)+1; }
          };
          const installMediaSessionGuard = reason => {
            mediaSessionGuard.installAttempts = (mediaSessionGuard.installAttempts||0)+1;
            const session = navigator.mediaSession;
            if (!session || typeof session.setActionHandler !== 'function') {
              mediaSessionGuard.installError = 'navigator.mediaSession.setActionHandler unavailable';
              reportMediaSessionGuard('install unavailable reason='+reason+' error='+mediaSessionGuard.installError);
              return false;
            }
            let owner = session;
            while (owner && !Object.prototype.hasOwnProperty.call(owner, 'setActionHandler')) owner = Object.getPrototypeOf(owner);
            if (!owner) owner = session;
            const original = session.setActionHandler;
            if (original && original.__aoiMediaSessionGuardWrapped === true) {
              mediaSessionGuard.installed = true;
              mediaSessionGuard.installError = '';
              return true;
            }
            if (typeof original !== 'function') {
              mediaSessionGuard.installError = 'setActionHandler is not callable';
              reportMediaSessionGuard('install failed reason='+reason+' error='+mediaSessionGuard.installError);
              return false;
            }
            const blocked = new Set(['seekbackward','seekforward','seekto']);
            const wrapped = function(action, handler, ...rest) {
              const name = String(action);
              const isBlockedAdd = blocked.has(name) && handler !== null && handler !== undefined;
              const record = mediaSessionGuard.actions[name] || { attempts:0, blocked:0, cleared:0, installed:0, failures:0, lastResult:'never' };
              record.attempts += 1;
              let actualHandler = handler;
              if (isBlockedAdd) {
                actualHandler = null;
                record.blocked += 1;
                mediaSessionGuard.blockedAttempts[name] = (mediaSessionGuard.blockedAttempts[name]||0)+1;
              }
              try {
                const result = original.call(this, action, actualHandler, ...rest);
                if (blocked.has(name) && actualHandler == null) record.cleared += 1;
                else if (actualHandler != null) record.installed += 1;
                record.lastResult = isBlockedAdd ? 'blocked-and-cleared' : (actualHandler == null ? 'cleared' : 'installed');
                mediaSessionGuard.actions[name] = record;
                if (isBlockedAdd) reportMediaSessionGuard('blocked MusicKit registration action='+name+'; cleared at document-start guard');
                return result;
              } catch (error) {
                record.failures += 1;
                record.lastResult = 'failed: '+String(error?.message||error);
                mediaSessionGuard.actions[name] = record;
                reportMediaSessionGuard('registration failed action='+name+' error='+String(error?.message||error)+'; isolated, continuing');
                // This wrapper is a per-action isolation boundary. Do not let
                // one unsupported action abort MusicKit's remaining handlers.
                return undefined;
              }
            };
            wrapped.__aoiMediaSessionGuardWrapped = true;
            let didInstall = false;
            try {
              const descriptor = Object.getOwnPropertyDescriptor(owner, 'setActionHandler');
              if (!descriptor || descriptor.configurable !== false) {
                Object.defineProperty(owner, 'setActionHandler', Object.assign({}, descriptor || {}, { value:wrapped, writable:true, configurable:true }));
                didInstall = session.setActionHandler === wrapped;
              }
            } catch (error) { mediaSessionGuard.installError = 'prototype interposition failed: '+String(error?.message||error); }
            if (!didInstall) {
              try { Object.defineProperty(session, 'setActionHandler', {value:wrapped, writable:true, configurable:true}); didInstall = session.setActionHandler === wrapped; }
              catch (error) { mediaSessionGuard.installError = 'instance interposition failed: '+String(error?.message||error); }
            }
            mediaSessionGuard.installed = didInstall;
            mediaSessionGuard.source = didInstall ? ('WKUserScript@'+String(reason||'unknown')) : 'unavailable';
            if (didInstall) {
              mediaSessionGuard.installError = '';
              // Clear handlers which may have been registered before the guard
              // became available; subsequent registrations are intercepted.
              for (const action of blocked) {
                const record = mediaSessionGuard.actions[action] || {attempts:0,blocked:0,cleared:0,installed:0,failures:0,lastResult:'never'};
                record.attempts += 1;
                try {
                  original.call(session, action, null);
                  record.cleared += 1;
                  record.lastResult = 'initial-clear-success';
                  mediaSessionGuard.actions[action] = record;
                  reportMediaSessionGuard('initial clear result action='+action+' result=success');
                } catch (error) {
                  record.failures += 1; record.lastResult = 'initial clear failed: '+String(error?.message||error);
                  mediaSessionGuard.actions[action] = record;
                  reportMediaSessionGuard('initial clear result action='+action+' result=failed error='+String(error?.message||error));
                }
              }
              reportMediaSessionGuard('installed source='+mediaSessionGuard.source+' reason='+reason+' blocked=seekbackward,seekforward,seekto');
            } else {
              if (!mediaSessionGuard.installError) mediaSessionGuard.installError = 'could not replace setActionHandler';
              reportMediaSessionGuard('install failed reason='+reason+' error='+mediaSessionGuard.installError);
            }
            return didInstall;
          };
          window.__aoiInstallMediaSessionGuard = installMediaSessionGuard;
          try { installMediaSessionGuard('documentStart'); }
          catch (error) { mediaSessionGuard.installError = String(error?.message||error); reportMediaSessionGuard('install threw '+mediaSessionGuard.installError); }
          document.addEventListener('DOMContentLoaded', () => {
            try { if (!mediaSessionGuard.installed) installMediaSessionGuard('DOMContentLoaded'); }
            catch (error) { mediaSessionGuard.installError = String(error?.message||error); reportMediaSessionGuard('DOMContentLoaded retry threw '+mediaSessionGuard.installError); }
          }, {once:true});

          window.alert = value => { report('alert', value); };
          window.confirm = value => { report('confirm', value); return false; };
          window.prompt = value => { report('prompt', value); return null; };
          const isAppleAuthorizationDialog = node => {
            const text = `${node.getAttribute?.('aria-label')||''} ${node.getAttribute?.('title')||''} ${node.textContent||''} ${node.id||''} ${node.className||''}`;
            return /sign[ -]?in|log[ -]?in|authorize|authorization|apple music|continue with apple|allow access|media user token|订阅|登录|授权|Apple Music/i.test(text);
          };
          const hunt = root => {
            try {
              const selector = '[role="dialog"],dialog,[aria-modal="true"],.modal,.modal-dialog,.alert-dialog';
              root.querySelectorAll?.(selector).forEach(node => {
                if (node.dataset?.aoiGuarded || isAppleAuthorizationDialog(node)) return;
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
        if developerToken.isEmpty { appendLog("CONFIG ERROR: AOIDeveloperToken missing; MusicKit authorization and Catalog API cannot work") }
        if relayBase.isEmpty { appendLog("CONFIG WARNING: AOIRelayBase missing; relay unavailable") }
    }

    private func injectConfiguration(into html: String) -> String {
        let config: [String: Any] = ["developerToken": developerToken, "relayBase": relayBase, "storefront": "cn", "relayEnabled": AppSettings.shared.relayEnabled]
        guard let data = try? JSONSerialization.data(withJSONObject: config), let json = String(data: data, encoding: .utf8) else { return html }
        // Synchronize the native preference on every engine load. This also
        // overrides the legacy localStorage value that older builds seeded as
        // enabled by default. A deliberate user opt-in remains persisted in
        // UserDefaults and is restored here on the next launch.
        let script = """
        <script>
        window.AOI_CONFIG=Object.assign({},window.AOI_CONFIG||{},\(json));
        try {
          localStorage.setItem('aoi-relay', window.AOI_CONFIG.relayEnabled === true ? '1' : '0');
        } catch (_) {}
        </script>
        """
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
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode), let html = String(data: data, encoding: .utf8), isValidEngineHTML(html) else {
                appendLog("engine update rejected: invalid response or HTML")
                return
            }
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
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        logs.append("\(formatter.string(from: Date()))  \(line)")
        if logs.count > 80 { logs.removeFirst(logs.count - 80) }
    }

    /// Calls an engine method and observes both synchronous JS errors and a
    /// returned Promise rejection. The old bridge only observed evaluation
    /// errors, so async authorize() failures could disappear silently.
    func call(_ method: String, args: [Any] = []) {
        guard let data = try? JSONSerialization.data(withJSONObject: args, options: [.fragmentsAllowed]), let json = String(data: data, encoding: .utf8) else {
            appendLog("bridge encode failed: \(method)")
            return
        }
        let safe = method.filter { $0.isLetter || $0.isNumber || $0 == "_" }
        guard !safe.isEmpty else { return }
        let generation = bridgeGeneration.replacingOccurrences(of: "'", with: "")
        let js = """
        (() => {
          const method = '\(safe)';
          const generation = '\(generation)';
          const report = (type, payload) => {
            try { window.webkit?.messageHandlers?.aoi?.postMessage({generation, type, ...payload}); } catch (_) {}
          };
          try {
            const engine = window.AoiEngine;
            if (!engine || typeof engine[method] !== 'function') {
              report('error', {message: method + ': engine method unavailable (AoiEngine not initialized)'});
              return null;
            }
            const result = engine[method](...\(json));
            if (result && typeof result.then === 'function') {
              result.then(value => {
                if (method === 'authorize' || method === 'initMK') report('commandResult', {method, success:true, value: method === 'initMK' ? 'initialized' : 'completed'});
              }).catch(error => {
                report('error', {message: method + ': ' + String(error?.message || error)});
              });
            } else if (method === 'authorize' || method === 'initMK') {
              report('commandResult', {method, success:true, value:'completed'});
            }
            return null;
          } catch (error) {
            report('error', {message: method + ': ' + String(error?.message || error)});
            return null;
          }
        })();
        """
        guard let webView else {
            let detail = "\(method): WKWebView is not attached"
            lastError = detail
            appendLog("bridge call rejected: \(detail)")
            return
        }
        webView.evaluateJavaScript(js) { [weak self] _, error in
            guard let error else { return }
            Task { @MainActor in
                self?.lastError = "\(method): \(error.localizedDescription)"
                self?.appendLog("bridge \(method): \(error.localizedDescription)")
            }
        }
    }

    func authorize() {
        guard isReady else {
            lastError = "Playback engine is not ready. Initialization has been requested."
            appendLog("authorize requested before ready; triggering initMK instead of dropping the request")
            call("initMK")
            return
        }
        // Temporarily route touches to the engine surface. Normally the hidden
        // WKWebView is completely pass-through; during authorization it may
        // host an in-page consent surface instead of opening a child window.
        setAuthorizationInProgress(true)
        call("authorize")
    }

    private func setAuthorizationInProgress(_ active: Bool) {
        authorizationInProgress = active
        hostContainer?.setAuthorizationInProgress(active)
        if !active { webView?.isUserInteractionEnabled = false }
    }

    func retryInitialization() {
        appendLog("manual engine initialization retry requested")
        call("initMK")
    }

    func attachHostContainer(_ container: EngineHostContainer) {
        hostContainer = container
        if let webView { container.setEngineView(webView) }
    }

    private func presentAuthorizationPopup(_ popup: WKWebView) {
        authorizationPopup?.removeFromSuperview()
        authorizationPopup = popup
        setAuthorizationInProgress(true)
        hostContainer?.presentPopup(popup)
        appendLog("MusicKit authorization popup presented")
    }

    private func dismissAuthorizationPopup(_ popup: WKWebView) {
        hostContainer?.dismissPopup(popup)
        if authorizationPopup === popup { authorizationPopup = nil }
        setAuthorizationInProgress(false)
        appendLog("MusicKit authorization popup closed")
        call("authState")
    }

    func unauthorize() { call("unauthorize") }
    func authState() { call("authState") }
    func recoverAuth() { call("recoverAuth") }
    func playQueue(ids: [String], startIndex: Int, shuffle: Bool, targetID: String? = nil) {
        var arguments: [Any] = [ids, startIndex, shuffle]
        arguments.append(targetID.map { $0 as Any } ?? NSNull())
        call("playQueue", args: arguments)
    }
    func playStation(_ id: String) { call("playStation", args: [id]) }
    func enqueueItems(_ urls: [String], ids: [String], placement: String, requestID: String) {
        guard !urls.isEmpty, !ids.isEmpty, !requestID.isEmpty, placement == "next" || placement == "later" else {
            appendLog("bridge enqueue rejected urls=\(urls.count) ids=\(ids.count) placement=\(placement) request=\(requestID)")
            return
        }
        call("enqueueItems", args: [urls, placement, ids, requestID])
    }
    func play() { call("play") }
    func pause() { call("pause") }
    func next() { call("next") }
    func prev() { call("prev") }
    func seek(_ time: Double, requestID: String) {
        appendLog("Bridge seek request id=\(requestID) target=\(String(format: "%.2f", time))s")
        call("seek", args: [time, requestID])
    }
    func jumpTo(_ index: Int) { call("jumpTo", args: [index]) }
    func setRepeat(_ mode: Int) { call("setRepeat", args: [mode]) }
    func setShuffle(_ value: Bool) { call("setShuffle", args: [value]) }
    func notifyForeground(_ active: Bool) { call("foreground", args: [active]) }

    func ensureAlive() async -> Bool {
        guard isReady else {
            retryInitialization()
            return false
        }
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
        case "boot":
            if body["ready"] as? Bool == false { isReady = false }
            if let version = body["version"] as? String { engineVersion = version }
            appendLog("engine boot version=\(engineVersion) ready=\(body["ready"] ?? "?")")
        case "ready":
            isReady = true
            lastError = nil
            initializationStage = "ready"
            initializationDetail = body["listenersInstalled"] as? Bool == true
                ? "MusicKit configured; required playback event listeners installed"
                : "MusicKit configured; required playback event listener binding incomplete, run Health Check and inspect logs"
            if let version = body["version"] as? String { engineVersion = version }
            appendLog("engine ready version=\(engineVersion)")
        case "initStatus":
            initializationStage = body["stage"] as? String ?? initializationStage
            initializationDetail = body["detail"] as? String ?? ""
            if initializationStage == "failed" { isReady = false }
            appendLog("engine init stage=\(initializationStage) detail=\(initializationDetail)")
        case "auth":
            isAuthorized = body["isAuthorized"] as? Bool ?? isAuthorized
            storefront = body["storefront"] as? String ?? storefront
            musicUserToken = body["musicUserToken"] as? String
            APIClient.shared.setMusicUserToken(musicUserToken)
            appendLog("auth authorized=\(isAuthorized) storefront=\(storefront) mut=\(body["mut"] as? Bool ?? false)")
        case "pong":
            Player.shared.appendPlaybackDiagnostics(reason: "healthCheck.pong")
            if let diagnostics = body["diagnostics"] as? [String: Any] {
                if JSONSerialization.isValidJSONObject(diagnostics),
                   let data = try? JSONSerialization.data(withJSONObject: diagnostics, options: [.sortedKeys]),
                   let json = String(data: data, encoding: .utf8) {
                    appendLog("engine health diagnostics: \(json)")
                }
                if let bindings = diagnostics["eventBindings"] as? [String: [String: Any]] {
                    for name in ["playbackTimeDidChange", "playbackStateDidChange", "nowPlayingItemDidChange"] {
                        guard let record = bindings[name] else { appendLog("health event binding \(name)=missing"); continue }
                        appendLog("health event binding \(name) owner=\(record["owner"] ?? "?") installed=\(record["installed"] ?? false) count=\(record["count"] ?? 0) error=\(record["error"] ?? "")")
                    }
                }
                if let polling = diagnostics["polling"] as? [String: Any] {
                    appendLog("health progress poll target=\(polling["targetIntervalMs"] ?? "?")ms actualLast=\(polling["lastIntervalMs"] ?? "?")ms actualMax=\(polling["maxIntervalMs"] ?? "?")ms hiddenTicks=\(polling["hiddenTicks"] ?? "?")")
                }
                if let queue = diagnostics["queue"] as? [String: Any] {
                    appendLog("health native queue requested=\(queue["requestedCount"] ?? "?") accepted=\(queue["acceptedCount"] ?? "?") dropped=\(queue["droppedCount"] ?? "?") actual=\(queue["actualCount"] ?? "?") verified=\(queue["verified"] ?? false) appQueue=\(queue["appQueueCount"] ?? "?") setQueueCalls=\(queue["setQueueCalls"] ?? "?") lastError=\(queue["lastError"] ?? "")")
                }
                if let seeks = diagnostics["seeks"] as? [String: Any] {
                    appendLog("health seek requests=\(seeks["requests"] ?? "?") actualCalls=\(seeks["actualCalls"] ?? "?") completed=\(seeks["completed"] ?? "?") failed=\(seeks["failed"] ?? "?") lastRequest=\(seeks["lastRequestId"] ?? "?") lastTarget=\(seeks["lastTarget"] ?? "?")")
                }
                if let playback = diagnostics["playback"] as? [String: Any] {
                    appendLog("health playback source=\(playback["source"] ?? "?") instanceType=\(playback["instanceIsPlayingType"] ?? "?") instanceValue=\(playback["instanceIsPlaying"] ?? "?") progressAdvancing=\(playback["progressAdvancing"] ?? "?")")
                }
                if let mediaSession = diagnostics["mediaSession"] as? [String: Any] {
                    appendLog("health MediaSession action registrations=\(mediaSession["actionRegistrations"] ?? [:])")
                }
                if let guardInfo = diagnostics["mediaSessionGuard"] as? [String: Any] {
                    appendLog("health MediaSession guard installed=\(guardInfo["installed"] ?? false) source=\(guardInfo["source"] ?? "?") installError=\(guardInfo["installError"] ?? "") blockedAttempts=\(guardInfo["blockedAttempts"] ?? [:]) actions=\(guardInfo["actions"] ?? [:])")
                }
                if let bridge = diagnostics["bridge"] as? [String: Any] {
                    appendLog("health bridge postSuccess=\(bridge["postSuccess"] ?? "?") postFailures=\(bridge["postFailures"] ?? "?") lastType=\(bridge["lastType"] ?? "?") lastError=\(bridge["lastError"] ?? "")")
                }
            } else {
                appendLog("engine health pong received without diagnostics table")
            }
            if let nonce = body["nonce"] as? String, let waiter = pendingPongs.removeValue(forKey: nonce) {
                waiter.resume(returning: body["ready"] as? Bool == true)
            }
        case "mediaSessionGuardLog":
            appendLog(body["message"] as? String ?? "MediaSession guard event")
        case "commandResult":
            appendLog("engine command \(body["method"] ?? "?") success=\(body["success"] ?? false)")
            if body["method"] as? String == "authorize" {
                lastError = nil
                setAuthorizationInProgress(false)
                if let popup = authorizationPopup { dismissAuthorizationPopup(popup) }
            }
        case "error":
            lastError = body["message"] as? String ?? "Unknown engine error"
            appendLog("engine error: \(lastError ?? "")")
            if lastError?.hasPrefix("authorize:") == true {
                setAuthorizationInProgress(false)
                if let popup = authorizationPopup { dismissAuthorizationPopup(popup) }
            }
        case "log": appendLog(body["message"] as? String ?? body["text"] as? String ?? "engine log")
        case "domdialog", "jsdialog": appendLog("dialog intercepted \(type): \(body["detail"] as? String ?? body["message"] as? String ?? "")")
        case "previewHealed": appendLog("previewHealed song=\(body["songId"] ?? "?") duration=\(body["duration"] ?? "?")")
        case "previewExhausted": appendLog("legacy previewExhausted received; no fallback action")
        case "foreground": appendLog("engine foreground active=\(body["active"] ?? "?") epoch=\(body["epoch"] ?? "?")")
        default: break
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { appendLog("engine page loaded") }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { appendLog("engine navigation failed: \(error.localizedDescription)") }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { appendLog("engine provisional navigation failed: \(error.localizedDescription)") }

    // MusicKit's web authorization flow may open a separate sign-in window.
    // A WKWebView without a UI delegate silently drops target=_blank windows.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard navigationAction.targetFrame == nil else { return nil }
        let popup = WKWebView(frame: .zero, configuration: configuration)
        popup.navigationDelegate = self
        popup.uiDelegate = self
        popup.isOpaque = false
        popup.backgroundColor = .clear
        popup.scrollView.backgroundColor = .clear
        popup.allowsBackForwardNavigationGestures = false
        presentAuthorizationPopup(popup)
        return popup
    }

    func webViewDidClose(_ webView: WKWebView) {
        dismissAuthorizationPopup(webView)
    }

    static let fallbackHTML = "<!doctype html><html><body><script>window.AoiEngine={ENGINE_VERSION:'fallback'};window.webkit.messageHandlers.aoi.postMessage({generation:window.__aoiBridgeGeneration||'',type:'error',message:'engine.html missing'});</script></body></html>"
}

final class EngineHostContainer: UIView {
    private weak var engineView: WKWebView?
    private weak var popupView: WKWebView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = false
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = false
    }

    func setEngineView(_ view: WKWebView) {
        if engineView !== view {
            engineView?.removeFromSuperview()
            engineView = view
            addSubview(view)
        }
        view.frame = bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        // The engine page remains passive outside the brief authorization flow.
        view.isUserInteractionEnabled = false
        sendSubviewToBack(view)
    }

    func setAuthorizationInProgress(_ active: Bool) {
        engineView?.isUserInteractionEnabled = active
    }

    func presentPopup(_ popup: WKWebView) {
        popupView?.removeFromSuperview()
        popupView = popup
        addSubview(popup)
        popup.frame = bounds
        popup.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        popup.isUserInteractionEnabled = true
        popup.isHidden = false
        bringSubviewToFront(popup)
        setNeedsLayout()
    }

    func dismissPopup(_ popup: WKWebView) {
        guard popupView === popup else { return }
        popup.removeFromSuperview()
        popupView = nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        engineView?.frame = bounds
        popupView?.frame = bounds
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        // Returning nil makes the transparent host pass touches to the SwiftUI
        // app. During authorization, route touches only into the popup.
        if let popup = popupView, !popup.isHidden {
            let pointInPopup = convert(point, to: popup)
            return popup.hitTest(pointInPopup, with: event) ?? popup
        }
        if let engineView, engineView.isUserInteractionEnabled {
            let pointInEngine = convert(point, to: engineView)
            return engineView.hitTest(pointInEngine, with: event) ?? engineView
        }
        return nil
    }
}

struct HiddenEngineHost: UIViewRepresentable {
    @ObservedObject var bridge: EngineBridge

    func makeUIView(context: Context) -> EngineHostContainer {
        bridge.start()
        let container = EngineHostContainer()
        bridge.attachHostContainer(container)
        return container
    }

    func updateUIView(_ uiView: EngineHostContainer, context: Context) {
        bridge.attachHostContainer(uiView)
    }
}
