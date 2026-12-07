import AppIntents
import Foundation

struct TogglePlaybackIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "切换播放状态"
    static var description = IntentDescription("播放或暂停 AoiMusic")
    func perform() async throws -> some IntentResult {
#if AOI_MAIN_APP
        await MainActor.run { Player.shared.togglePlayback() }
#else
        WidgetSharedStore.enqueue(.toggle)
#endif
        return .result()
    }
}

struct NextPlaybackIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "下一首"
    static var description = IntentDescription("播放下一首歌曲")
    func perform() async throws -> some IntentResult {
#if AOI_MAIN_APP
        await MainActor.run { Player.shared.next() }
#else
        WidgetSharedStore.enqueue(.next)
#endif
        return .result()
    }
}

struct PreviousPlaybackIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "上一首"
    static var description = IntentDescription("播放上一首歌曲")
    func perform() async throws -> some IntentResult {
#if AOI_MAIN_APP
        await MainActor.run { Player.shared.previous() }
#else
        WidgetSharedStore.enqueue(.previous)
#endif
        return .result()
    }
}
