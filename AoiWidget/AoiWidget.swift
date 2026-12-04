import Foundation
import WidgetKit
import SwiftUI
import AppIntents
import UIKit

struct AoiWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetPlaybackSnapshot
    let artworkData: Data?
}
struct AoiWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> AoiWidgetEntry { AoiWidgetEntry(date: Date(), snapshot: .empty, artworkData: nil) }
    func getSnapshot(in context: Context, completion: @escaping (AoiWidgetEntry) -> Void) {
        completion(AoiWidgetEntry(date: Date(), snapshot: WidgetSharedStore.read(), artworkData: nil))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<AoiWidgetEntry>) -> Void) {
        Task {
            let value = WidgetSharedStore.read()
            var image: Data?
            if let raw = value.artworkURL, let url = URL(string: raw) { image = try? await URLSession.shared.data(from: url).0 }
            let entry = AoiWidgetEntry(date: Date(), snapshot: value, artworkData: image)
            completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(60))))
        }
    }
}

struct AoiWidgetView: View {
    let entry: AoiWidgetEntry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        Group { if family == .systemSmall { small } else { medium } }
            .padding(.horizontal, 10).padding(.vertical, 9)
            .containerBackground(Color(uiColor: .secondarySystemBackground), for: .widget)
    }
    private var small: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                artwork.frame(width: 50, height: 50).background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.snapshot.title).font(.system(size: 11, weight: .semibold)).lineLimit(2)
                    Text(entry.snapshot.artist).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            Spacer(minLength: 0)
            controls(spacing: 18).frame(maxWidth: .infinity)
        }
    }
    private var medium: some View {
        HStack(spacing: 12) {
            artwork.frame(width: 72, height: 72).background(.quaternary, in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 6) {
                Text(entry.snapshot.title).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                Text(entry.snapshot.artist).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                controls(spacing: 28).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
    @ViewBuilder private var artwork: some View {
        if let data = entry.artworkData, let image = UIImage(data: data) {
            Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Image(systemName: "music.note").font(.title2).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
    private func controls(spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            Button(intent: PreviousPlaybackIntent()) { Image(systemName: "backward.end.fill").frame(width: 28, height: 30).contentShape(Rectangle()) }.accessibilityLabel("上一首")
            Button(intent: TogglePlaybackIntent()) { Image(systemName: entry.snapshot.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 16, weight: .bold)).frame(width: 32, height: 30).contentShape(Rectangle()) }.accessibilityLabel(entry.snapshot.isPlaying ? "暂停" : "播放")
            Button(intent: NextPlaybackIntent()) { Image(systemName: "forward.end.fill").frame(width: 28, height: 30).contentShape(Rectangle()) }.accessibilityLabel("下一首")
        }.buttonStyle(.plain).font(.system(size: 13, weight: .semibold))
    }
}

@main
struct AoiWidget: Widget {
    let kind = "AoiMusicPlayerWidget"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AoiWidgetProvider()) { entry in AoiWidgetView(entry: entry) }
            .configurationDisplayName("AoiMusic 播放器")
            .description("查看当前播放歌曲并控制播放")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}
