import SwiftUI
import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    func applicationWillTerminate(_ application: UIApplication) {
        LiveActivityManager.shared.endAll()
    }
}

@main
struct BilibiliLiveApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var session = SessionStore()
    @StateObject private var player = LivePlayer()
    @State private var showSplash = true
    @Environment(\.scenePhase) private var scenePhase

    init() {
        LiveNotifier.shared.registerBackgroundTask { KeychainStore.load() ?? "" }
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                LiveListView()
                    .environmentObject(session)
                    .environmentObject(player)
                if showSplash {
                    SplashView()
                        .transition(.opacity)
                        .zIndex(1)
                }
            }
            .onAppear {
                BilibiliAPI.shared.cookie = session.cookie
                LiveActivityManager.shared.endAll()
                LiveNotifier.shared.requestPermission()
                LiveNotifier.shared.scheduleBackgroundCheck()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.9) {
                    withAnimation(.easeOut(duration: 0.45)) {
                        showSplash = false
                    }
                }
            }
            .onChange(of: session.cookie) { _, newValue in
                BilibiliAPI.shared.cookie = newValue
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background {
                    LiveNotifier.shared.scheduleBackgroundCheck()
                }
            }
            .onChange(of: session.user) { _, newValue in
                LiveActivityManager.shared.danmuUID = newValue?.mid ?? 0
            }
        }
    }
}

/// Launch splash: white background, blue liquid-glass BiliLive wordmark.
struct SplashView: View {
    @State private var appeared = false

    var body: some View {
        ZStack {
            Color.white
                .ignoresSafeArea()
            Image(uiImage: UIImage(contentsOfFile: Bundle.main.path(forResource: "wordmark-blue", ofType: "png") ?? "") ?? UIImage())
                .resizable()
                .scaledToFit()
                .frame(width: 330)
                .scaleEffect(appeared ? 1 : 0.82)
                .opacity(appeared ? 1 : 0)
        }
        .onAppear {
            withAnimation(.spring(response: 0.65, dampingFraction: 0.72)) {
                appeared = true
            }
        }
    }
}
