import SwiftUI

@main
struct BilibiliLiveApp: App {
    @StateObject private var session = SessionStore()
    @StateObject private var player = LivePlayer()

    var body: some Scene {
        WindowGroup {
            LiveListView()
                .environmentObject(session)
                .environmentObject(player)
                .onAppear {
                    BilibiliAPI.shared.cookie = session.cookie
                }
                .onChange(of: session.cookie) { _, newValue in
                    BilibiliAPI.shared.cookie = newValue
                }
                .onChange(of: session.user) { _, newValue in
                    LiveActivityManager.shared.danmuUID = newValue?.mid ?? 0
                }
        }
    }
}
