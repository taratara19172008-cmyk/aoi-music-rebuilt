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
    func placeholder(in context: Context) -> AoiWidgetEntry {
        AoiWidgetEntry(date: Date(), snapshot: .empty, artworkData: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (AoiWidgetEntry) -> Void) {
        let value = WidgetSharedStore.read()
        completion(AoiWidgetEntry(date: Date(), snapshot: value, artworkData: value.artworkData))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<AoiWidgetEntry>) -> Void) {
        Task {
            let value = WidgetSharedStore.read()
            // Main-app App Group image cache is the primary source. Downloading
            // from artworkURL remains a fallback for older snapshots/installations.
            var image = value.artworkData
            if image == nil, let raw = value.artworkURL, let url = URL(string: raw) {
                image = try? await URLSession.shared.data(from: url).0
            }
            let entry = AoiWidgetEntry(date: Date(), snapshot: value, artworkData: image)
            completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(60))))
        }
    }
}

struct AoiWidgetView: View {
    let entry: AoiWidgetEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if family == .systemSmall { small } else { medium }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .containerBackground(for: .widget) {
            if #available(iOS 26.0, *) {
                // Let WidgetKit provide the system Liquid Glass surface.
                Color.clear
            } else {
                RoundedRectangle(cornerRadius: 22)
                    .fill(.ultraThinMaterial)
                    .overlay(Color.white.opacity(0.07))
                    .overlay(RoundedRectangle(cornerRadius: 22).stroke(.white.opacity(0.24), lineWidth: 1))
            }
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                artwork.frame(width: 50, height: 50)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.snapshot.title).font(.system(size: 11, weight: .semibold)).lineLimit(2)
                    Text(entry.snapshot.artist).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            Spacer(minLength: 0)
            controls(spacing: 13).frame(maxWidth: .infinity)
        }
    }

    private var medium: some View {
        HStack(spacing: 12) {
            artwork.frame(width: 78, height: 78)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 6) {
                Text(entry.snapshot.title).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                Text(entry.snapshot.artist).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                controls(spacing: 22).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private var artwork: some View {
        if let data = entry.artworkData, let image = UIImage(data: data) {
            // Never center-crop widget artwork.
            Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Image(systemName: "music.note").font(.title2).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func controls(spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            Button(intent: PreviousPlaybackIntent()) {
                Image(systemName: "backward.end.fill").frame(width: 32, height: 34).contentShape(Rectangle())
            }
            .accessibilityLabel("上一首")

            Button(intent: TogglePlaybackIntent()) {
                Image(systemName: entry.snapshot.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 16, weight: .bold))
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(entry.snapshot.isPlaying ? "暂停" : "播放")

            Button(intent: NextPlaybackIntent()) {
                Image(systemName: "forward.end.fill").frame(width: 32, height: 34).contentShape(Rectangle())
            }
            .accessibilityLabel("下一首")
        }
        .buttonStyle(.plain)
        .font(.system(size: 13, weight: .semibold))
        .frame(maxWidth: .infinity)
    }
}

@main
struct AoiWidget: Widget {
    let kind = "AoiMusicPlayerWidget"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AoiWidgetProvider()) { entry in
            AoiWidgetView(entry: entry)
        }
        .configurationDisplayName("AoiMusic 播放器")
        .description("查看当前播放歌曲并控制播放")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
