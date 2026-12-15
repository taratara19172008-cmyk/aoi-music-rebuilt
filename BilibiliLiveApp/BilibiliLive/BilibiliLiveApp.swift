import SwiftUI

@main
struct BilibiliLiveApp: App {
    @StateObject private var session = SessionStore()
    @StateObject private var player = LivePlayer()
    @State private var showSplash = true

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
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.9) {
                    withAnimation(.easeOut(duration: 0.45)) {
                        showSplash = false
                    }
                }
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

/// Launch splash: white background, blue liquid-glass BiliLive wordmark.
struct SplashView: View {
    @State private var appeared = false

    var body: some View {
        ZStack {
            Color.white
                .ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: "tv.fill")
                    .font(.system(size: 54, weight: .bold))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [bilibiliBlue, bilibiliBlue.opacity(0.65)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Text("BiliLive")
                    .font(.system(size: 52, weight: .heavy, design: .rounded))
                    .italic()
                    .foregroundStyle(
                        LinearGradient(
                            colors: [
                                Color(red: 0.45, green: 0.85, blue: 1.0),
                                bilibiliBlue,
                                Color(red: 0.05, green: 0.55, blue: 0.85)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .shadow(color: bilibiliBlue.opacity(0.35), radius: 12, x: 0, y: 6)
            }
            .padding(.horizontal, 38)
            .padding(.vertical, 30)
            .liveGlass(radius: 36, interactive: false)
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
