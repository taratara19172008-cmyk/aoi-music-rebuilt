import SwiftUI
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
                .task { EngineBridge.shared.start() }
        }
    }
}
