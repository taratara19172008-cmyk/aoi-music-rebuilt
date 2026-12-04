import SwiftUI
import AVKit
import MediaPlayer
import UIKit

@MainActor
final class ArtworkLoader: ObservableObject {
    static let cache = NSCache<NSURL, UIImage>()
    @Published var image: UIImage?
    private var task: Task<Void, Never>?
    func load(_ url: URL?) {
        task?.cancel(); image = nil
        guard let url else { return }
        if let cached = Self.cache.object(forKey: url as NSURL) { image = cached; return }
        task = Task {
            guard let (data, _) = try? await URLSession.shared.data(from: url), !Task.isCancelled, let value = UIImage(data: data) else { return }
            Self.cache.setObject(value, forKey: url as NSURL)
            image = value
        }
    }
}

struct ArtworkView: View {
    var url: URL?
    var size: CGFloat? = nil
    var cornerRadius: CGFloat = 16
    @StateObject private var loader = ArtworkLoader()
    var body: some View {
        Group {
            if let image = loader.image { Image(uiImage: image).resizable().scaledToFit() }
            else {
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(.quaternary)
                    Image(systemName: "music.note").font(.system(size: (size ?? 54) * 0.32, weight: .light)).foregroundStyle(.secondary)
                }
            }
        }.frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)).task(id: url) { loader.load(url) }
    }
}

struct MotionArtworkView: View {
    let item: MusicItem
    var fallback: URL?
    @State private var player: AVPlayer?
    @State private var observer: NSObjectProtocol?
    var body: some View {
        ZStack {
            if let player { MotionPlayerSurface(player: player) }
            else { ArtworkView(url: fallback ?? item.artworkURL, cornerRadius: 0).frame(maxWidth: .infinity, maxHeight: .infinity).clipped() }
        }
        .task(id: item.id) {
            if let observer { NotificationCenter.default.removeObserver(observer); self.observer = nil }
            player?.pause(); player = nil
            guard AppSettings.shared.showMotionArtwork else { return }
            let resolvedURL: URL?
            if let known = item.editorialVideoURL { resolvedURL = known }
            else { resolvedURL = await APIClient.shared.motionArtworkURL(for: item, storefront: EngineBridge.shared.storefront) }
            guard let url = resolvedURL, !Task.isCancelled else { return }
            let value = AVPlayer(url: url)
            value.isMuted = true
            value.actionAtItemEnd = .none
            player = value
            value.play()
            observer = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: value.currentItem, queue: .main) { _ in value.seek(to: .zero); value.play() }
        }
        .onDisappear {
            if let observer { NotificationCenter.default.removeObserver(observer); self.observer = nil }
            player?.pause(); player?.replaceCurrentItem(with: nil); player = nil
        }
    }
}

struct MotionPlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> PlayerLayerView { let v = PlayerLayerView(); v.playerLayer.player = player; v.playerLayer.videoGravity = .resizeAspectFill; return v }
    func updateUIView(_ uiView: PlayerLayerView, context: Context) { uiView.playerLayer.player = player }
}
final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

struct AlbumCard: View {
    let item: MusicItem
    var onTap: () -> Void
    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 7) {
                ArtworkView(url: item.artworkURL, size: 142)
                Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(item.artistName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }.frame(width: 142, alignment: .leading)
        }.buttonStyle(.plain)
    }
}
struct PlaylistCard: View {
    let item: MusicItem
    var onTap: () -> Void
    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 7) {
                ArtworkView(url: item.artworkURL, size: 142)
                Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(AoiStrings.value("playlist")).font(.caption).foregroundStyle(.secondary)
            }.frame(width: 142, alignment: .leading)
        }.buttonStyle(.plain)
    }
}
struct StationCard: View {
    let station: RadioStation
    var onTap: () -> Void
    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 14) {
                ArtworkView(url: station.artworkURL, size: 68)
                VStack(alignment: .leading, spacing: 4) { Text(station.name).font(.headline); Text(AoiStrings.value("appleRadio")).font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Image(systemName: "play.fill").foregroundStyle(AppSettings.shared.accentTint)
            }.padding(12).aoiGlass(radius: 18)
        }.buttonStyle(.plain)
    }
}

struct TrackRow: View {
    let item: MusicItem
    var index: Int? = nil
    var isCurrent: Bool = false
    var onAddToPlaylist: (() -> Void)? = nil
    var onTap: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Button(action: onTap) {
                HStack(spacing: 11) {
                    if let index { Text("\(index + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 22) }
                    ArtworkView(url: item.artworkURL, size: 48, cornerRadius: 8)
                    VStack(alignment: .leading, spacing: 3) {
                        MarqueeText(text: item.title, font: .system(size: 15, weight: .medium), color: isCurrent ? AppSettings.shared.accentTint : .primary)
                        Text(item.artistName.isEmpty ? item.albumName : item.artistName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 3)
                    if isCurrent { Image(systemName: "waveform").foregroundStyle(AppSettings.shared.accentTint) }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Menu {
                Button { Player.shared.playSongs([item]) } label: { Label(AoiStrings.value("playNow"), systemImage: "play.fill") }
                Button { Player.shared.toggleFavorite(item) } label: { Label(Player.shared.isFavorite(item) ? AoiStrings.value("removeFavorite") : AoiStrings.value("addToFavorites"), systemImage: "heart") }
                if let onAddToPlaylist { Button(action: onAddToPlaylist) { Label(AoiStrings.value("addToPlaylist"), systemImage: "text.badge.plus") } }
            } label: { Image(systemName: "ellipsis").foregroundStyle(.secondary).padding(8).contentShape(Rectangle()) }.buttonStyle(.plain)
        }.padding(.vertical, 6)
    }
}

struct MarqueeText: View {
    let text: String
    var font: Font = .body
    var color: Color = .primary
    @State private var textWidth: CGFloat = 0
    @State private var containerWidth: CGFloat = 0
    @State private var offset: CGFloat = 0
    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 30) {
                Text(text).font(font).fixedSize(horizontal: true, vertical: false)
                if textWidth > containerWidth + 2 { Text(text).font(font).fixedSize(horizontal: true, vertical: false) }
            }
            .foregroundStyle(color)
            .offset(x: offset)
            .frame(height: proxy.size.height, alignment: .leading)
            .clipped()
            .onAppear {
                containerWidth = proxy.size.width
                textWidth = (text as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 15, weight: .medium)]).width
                guard textWidth > proxy.size.width + 2 else { return }
                let distance = textWidth + 30
                withAnimation(.linear(duration: max(5, Double(distance / 22))).delay(1).repeatForever(autoreverses: false)) { offset = -distance }
            }
        }.frame(height: 22)
    }
}

struct MiniPlayerView: View {
    @ObservedObject var player = Player.shared
    var body: some View {
        HStack(spacing: 10) {
            ArtworkView(url: player.currentItem?.artworkURL, size: 44, cornerRadius: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(player.currentItem?.title ?? "AoiMusic").font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(player.currentItem?.artistName ?? "Apple Music").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 5)
            Button { player.togglePlayback() } label: { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title3).frame(width: 38, height: 42) }
            Button { player.next() } label: { Image(systemName: "forward.end.fill").font(.title3).frame(width: 34, height: 42) }
        }.padding(.horizontal, 10).padding(.vertical, 6).aoiGlass(radius: 18).contentShape(Rectangle()).onTapGesture { player.showNowPlaying = true }
    }
}

struct SidebarView: View {
    @Binding var selection: AppTab
    @State private var dragY: CGFloat?
    @State private var dragging = false
    private let stride: CGFloat = 63
    var body: some View {
        ZStack(alignment: .top) {
            Capsule().fill(AppSettings.shared.accentTint.opacity(0.2)).frame(width: 56, height: 54)
                .offset(y: max(4, dragY ?? CGFloat(AppTab.allCases.firstIndex(of: selection) ?? 0) * stride + 4))
                .animation(dragging ? .linear(duration: 0.035) : .spring(response: 0.36, dampingFraction: 0.72), value: dragY)
            VStack(spacing: 9) {
                ForEach(AppTab.allCases) { tab in
                    Button { withAnimation(.spring(response: 0.36, dampingFraction: 0.72)) { selection = tab; dragY = nil; dragging = false } } label: {
                        VStack(spacing: 4) { Image(systemName: tab.symbol).font(.system(size: 19, weight: selection == tab ? .semibold : .regular)); Text(tab.title).font(.system(size: 9, weight: selection == tab ? .semibold : .regular)) }
                            .foregroundStyle(selection == tab ? AppSettings.shared.accentTint : .secondary).frame(width: 56, height: 54).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }.padding(.top, 4)
        }.frame(width: 64, height: stride * CGFloat(AppTab.allCases.count) + 8)
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { value in
                let index = min(max(Int((value.location.y - 4) / stride), 0), AppTab.allCases.count - 1)
                dragY = min(max(value.location.y - 27, 4), stride * CGFloat(AppTab.allCases.count - 1) + 4)
                dragging = true
                selection = AppTab.allCases[index]
            }.onEnded { value in
                let index = min(max(Int((value.location.y - 4) / stride), 0), AppTab.allCases.count - 1)
                withAnimation(.spring(response: 0.38, dampingFraction: 0.68)) { selection = AppTab.allCases[index]; dragY = nil; dragging = false }
            })
            .padding(.vertical, 7).aoiGlass(radius: 25)
    }
}

struct LyricsView: View {
    let lines: [LyricsLine]
    let currentTime: Double
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 18) {
                    ForEach(lines) { line in
                        Text(line.text).font(.title3.weight(line.start <= currentTime ? .semibold : .regular)).foregroundStyle(line.start <= currentTime ? AppSettings.shared.accentTint : .secondary).multilineTextAlignment(.center).id(line.id)
                    }
                }.padding(.vertical, 34).frame(maxWidth: .infinity)
            }.onChange(of: currentTime) { _, value in
                if let line = lines.last(where: { $0.start <= value }) { withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(line.id, anchor: .center) } }
            }
        }
    }
}

struct QueueView: View {
    @ObservedObject var player = Player.shared
    var body: some View {
        NavigationStack {
            List(Array(player.queue.enumerated()), id: \.element.id) { index, item in
                TrackRow(item: item, index: index, isCurrent: index == player.queuePosition) { player.jumpToQueue(index: index) }.listRowSeparator(.hidden)
            }.listStyle(.plain).navigationTitle(AoiStrings.value("queue"))
        }
    }
}

struct AddToPlaylistSheet: View {
    let item: MusicItem
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var player = Player.shared
    @State private var creating = false
    @State private var name = ""
    var body: some View {
        NavigationStack {
            List {
                Button { creating = true } label: { Label(AoiStrings.value("createPlaylist"), systemImage: "plus") }
                ForEach(player.libraryPlaylists) { playlist in
                    Button { Task { try? await player.addSong(item, to: playlist.id); dismiss() } } label: { Label(playlist.title, systemImage: "music.note.list") }
                }
            }.navigationTitle(AoiStrings.value("addToPlaylist"))
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(AoiStrings.value("done")) { dismiss() } } }
                .alert(AoiStrings.value("createPlaylist"), isPresented: $creating) {
                    TextField(AoiStrings.value("playlistName"), text: $name)
                    Button(AoiStrings.value("create")) {
                        Task {
                            if let id = try? await APIClient.shared.createPlaylist(name: name), !id.isEmpty { try? await APIClient.shared.addSongs([item.id], to: id) }
                            await player.refreshLibrary(); dismiss()
                        }
                    }
                    Button(AoiStrings.value("cancel"), role: .cancel) {}
                }
        }
    }
}

struct VolumeControlView: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView { let v = MPVolumeView(frame: .zero); v.showsRouteButton = false; return v }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}
struct AirPlayRouteView: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView { let v = AVRoutePickerView(frame: .zero); v.activeTintColor = UIColor(AppSettings.shared.accentTint); v.tintColor = .secondaryLabel; return v }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
struct GlassContainer<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { content.padding(14).aoiGlass(radius: 22) }
}
struct SongRecommendationCard: View {
    let item: MusicItem
    var onPlay: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(url: item.artworkURL, size: 58, cornerRadius: 10)
            VStack(alignment: .leading, spacing: 4) { Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1); Text(item.artistName).font(.caption).foregroundStyle(.secondary) }
            Spacer()
            Button(action: onPlay) { Image(systemName: "play.fill").padding(10).background(AppSettings.shared.accentTint.opacity(0.15), in: Circle()) }
        }.padding(10).aoiGlass(radius: 16)
    }
}
