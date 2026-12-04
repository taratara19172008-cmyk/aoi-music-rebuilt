import SwiftUI
import UIKit
import AVFoundation

@main
struct AoiMusicApp: App {
    @StateObject private var player = Player.shared
    @StateObject private var settings = AppSettings.shared
    init() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.allowAirPlay, .allowBluetoothA2DP])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch { print("[AoiMusic] Audio session setup failed: \(error)") }
    }
    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(player)
                .environmentObject(settings)
                .task { KeyboardRegionController.probe(); EngineBridge.shared.start() }
        }
    }
}

enum KeyboardRegionController {
    static func probe() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            let selector = NSSelectorFromString("setSafeAreaRegions:")
            let available = UIHostingController<AnyView>.instancesRespond(to: selector)
            EngineBridge.shared.appendLog("safeAreaRegions selector instancesRespond=\(available)")
            guard available else { EngineBridge.shared.appendLog("safeAreaRegions unavailable; no workaround claimed"); return }
            guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows).first(where: \.isKeyWindow), let root = window.rootViewController else {
                EngineBridge.shared.appendLog("safeAreaRegions probe: key window/root controller unavailable")
                return
            }
            guard let target = hostingController(in: root, selector: selector) else {
                EngineBridge.shared.appendLog("safeAreaRegions: no UIHostingController instance responds to the runtime selector")
                return
            }
            _ = target.perform(selector, with: NSNumber(value: 1))
            let readBack = target.value(forKey: "safeAreaRegions")
            EngineBridge.shared.appendLog("safeAreaRegions set attempted on \(NSStringFromClass(type(of: target))); KVC read-back=\(String(describing: readBack))")
            EngineBridge.shared.appendLog("startup geometry bounds=\(window.bounds) safeArea=\(window.safeAreaInsets)")
        }
    }
    private static func hostingController(
        in controller: UIViewController,
        selector: Selector
    ) -> UIViewController? {
        let className = NSStringFromClass(type(of: controller))
        if className.contains("UIHostingController"), controller.responds(to: selector) {
            return controller
        }
        if let presented = controller.presentedViewController,
           let match = hostingController(in: presented, selector: selector) {
            return match
        }
        for child in controller.children {
            if let match = hostingController(in: child, selector: selector) {
                return match
            }
        }
        return nil
    }
}
