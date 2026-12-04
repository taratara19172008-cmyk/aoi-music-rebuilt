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
        task?.cancel()
        image = nil
        guard let url else { return }
        if let cached = Self.cache.object(forKey: url as NSURL) { image = cached; return }
        task = Task {
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  !Task.isCancelled,
                  let value = UIImage(data: data) else { return }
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
            if let image = loader.image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(.quaternary)
                    Image(systemName: "music.note")
                        .font(.system(size: (size ?? 54) * 0.32, weight: .light))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .task(id: url) { loader.load(url) }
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
            player?.pause()
            player = nil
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
            observer = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: value.currentItem, queue: .main) { _ in
                value.seek(to: .zero)
                value.play()
            }
        }
        .onDisappear {
            if let observer { NotificationCenter.default.removeObserver(observer); self.observer = nil }
            player?.pause()
            player?.replaceCurrentItem(with: nil)
            player = nil
        }
    }
}

struct MotionPlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspectFill
        return view
    }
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
                ArtworkView(url: item.artworkURL, size: 142, cornerRadius: 13)
                Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(item.artistName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: 142, alignment: .leading)
            .padding(9)
            .aoiGlass(radius: 18, interactive: true)
        }
        .buttonStyle(.plain)
    }
}

struct PlaylistCard: View {
    let item: MusicItem
    var onTap: () -> Void
    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 7) {
                ArtworkView(url: item.artworkURL, size: 142, cornerRadius: 13)
                Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(AoiStrings.value("playlist")).font(.caption).foregroundStyle(.secondary)
            }
            .frame(width: 142, alignment: .leading)
            .padding(9)
            .aoiGlass(radius: 18, interactive: true)
        }
        .buttonStyle(.plain)
    }
}

struct StationCard: View {
    let station: RadioStation
    var onTap: () -> Void
    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 14) {
                ArtworkView(url: station.artworkURL, size: 68)
                VStack(alignment: .leading, spacing: 4) {
                    Text(station.name).font(.headline)
                    Text(AoiStrings.value("appleRadio")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "play.fill").foregroundStyle(AppSettings.shared.accentTint)
            }
            .padding(12)
            .aoiGlass(radius: 18, interactive: true)
        }
        .buttonStyle(.plain)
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
                    if let index {
                        Text("\(index + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 22)
                    }
                    ArtworkView(url: item.artworkURL, size: 48, cornerRadius: 8)
                    VStack(alignment: .leading, spacing: 3) {
                        MarqueeText(text: item.title, font: .system(size: 15, weight: .medium), color: isCurrent ? AppSettings.shared.accentTint : .primary)
                        Text(item.artistName.isEmpty ? item.albumName : item.artistName)
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 3)
                    if isCurrent { Image(systemName: "waveform").foregroundStyle(AppSettings.shared.accentTint) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                Button { Player.shared.playSongs([item]) } label: { Label(AoiStrings.value("playNow"), systemImage: "play.fill") }
                Button { Player.shared.toggleFavorite(item) } label: {
                    Label(Player.shared.isFavorite(item) ? AoiStrings.value("removeFavorite") : AoiStrings.value("addToFavorites"), systemImage: "heart")
                }
                if let onAddToPlaylist {
                    Button(action: onAddToPlaylist) { Label(AoiStrings.value("addToPlaylist"), systemImage: "text.badge.plus") }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(.secondary)
                    .padding(9)
                    .contentShape(Rectangle())
                    .aoiGlass(radius: 12)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

struct MarqueeText: View {
    let text: String
    var font: Font = .body
    var color: Color = .primary
    @State private var textWidth: CGFloat = 0
    @State private var offset: CGFloat = 0
    @State private var measuredContainerWidth: CGFloat = 0
    @State private var animationTask: Task<Void, Never>?

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                if textWidth <= proxy.size.width + 2 {
                    Text(text).font(font).foregroundStyle(color).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(spacing: 30) {
                        Text(text).font(font).fixedSize(horizontal: true, vertical: false)
                        Text(text).font(font).fixedSize(horizontal: true, vertical: false)
                    }
                    .foregroundStyle(color)
                    .offset(x: offset)
                    .frame(height: proxy.size.height, alignment: .leading)
                    .clipped()
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)
            .onAppear { measure(container: proxy.size.width) }
            .onChange(of: proxy.size.width) { _, width in measure(container: width) }
            .onChange(of: text) { _, _ in measure(container: proxy.size.width) }
        }
        .frame(height: 22)
    }

    private func measure(container: CGFloat) {
        animationTask?.cancel()
        measuredContainerWidth = container
        let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 15, weight: .medium)]
        textWidth = ceil((text as NSString).size(withAttributes: attributes).width)
        offset = 0
        guard textWidth > container + 2 else { return }
        let distance = textWidth + 30
        let duration = max(5, Double(distance / 22))
        animationTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            withAnimation(.linear(duration: duration).repeatForever(autoreverses: false)) {
                offset = -distance
            }
        }
    }
}

struct MiniPlayerView: View {
    @ObservedObject var player = Player.shared

    var body: some View {
        HStack(spacing: 10) {
            Button { player.showNowPlaying = true } label: {
                HStack(spacing: 10) {
                    ArtworkView(url: player.currentItem?.artworkURL, size: 44, cornerRadius: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(player.currentItem?.title ?? "AoiMusic").font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(player.currentItem?.artistName ?? "Apple Music").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer(minLength: 5)
            Button { player.togglePlayback() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title3).frame(width: 40, height: 42)
            }
            .buttonStyle(.plain)
            Button { player.next() } label: {
                Image(systemName: "forward.end.fill").font(.title3).frame(width: 38, height: 42)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .aoiGlass(radius: 19, interactive: true)
    }
}

struct SidebarView: View {
    @Binding var selection: AppTab
    @Binding var showFavorites: Bool
    @State private var dragY: CGFloat?
    @State private var dragging = false
    private let stride: CGFloat = 63
    private let itemHeight: CGFloat = 54

    private var selectedIndex: Int { AppTab.allCases.firstIndex(of: selection) ?? 0 }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                SidebarDropletShape()
                    .fill(AppSettings.shared.accentTint.opacity(0.22))
                    .overlay(SidebarDropletShape().stroke(.white.opacity(0.22), lineWidth: 1))
                    .frame(width: 60, height: itemHeight)
                    .shadow(color: AppSettings.shared.accentTint.opacity(0.22), radius: 12, y: 4)
                    .offset(y: max(4, dragY ?? CGFloat(selectedIndex) * stride + 4))
                    .animation(dragging ? nil : .spring(response: 0.38, dampingFraction: 0.72), value: dragY)

                VStack(spacing: 9) {
                    ForEach(AppTab.allCases) { tab in
                        Button {
                            withAnimation(.spring(response: 0.36, dampingFraction: 0.72)) {
                                selection = tab
                                dragY = nil
                                dragging = false
                            }
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: tab.symbol)
                                    .font(.system(size: 19, weight: selection == tab ? .semibold : .regular))
                                Text(tab.title)
                                    .font(.system(size: 9, weight: selection == tab ? .semibold : .regular))
                            }
                            .foregroundStyle(selection == tab ? AppSettings.shared.accentTint : .secondary)
                            .frame(width: 60, height: itemHeight)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 4)
            }
            .frame(height: stride * CGFloat(AppTab.allCases.count - 1) + itemHeight + 8)
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let index = min(max(Int((value.location.y - 4) / stride), 0), AppTab.allCases.count - 1)
                        // No animation during the gesture: the glass droplet follows
                        // the finger's vertical coordinate without lag or snapping.
                        dragY = min(max(value.location.y - 27, 4), stride * CGFloat(AppTab.allCases.count - 1) + 4)
                        dragging = true
                        selection = AppTab.allCases[index]
                    }
                    .onEnded { value in
                        let index = min(max(Int((value.location.y - 4) / stride), 0), AppTab.allCases.count - 1)
                        withAnimation(.spring(response: 0.40, dampingFraction: 0.68)) {
                            selection = AppTab.allCases[index]
                            dragY = nil
                            dragging = false
                        }
                    }
            )

            Spacer(minLength: 8)
            Button { showFavorites = true } label: {
                VStack(spacing: 4) {
                    Image(systemName: "heart.fill").font(.system(size: 18, weight: .medium))
                    Text(AoiStrings.value("favorites")).font(.system(size: 9, weight: .medium))
                }
                .foregroundStyle(AppSettings.shared.accentTint)
                .frame(width: 56, height: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.bottom, 5)
        }
        .frame(width: 64)
        .frame(maxHeight: .infinity)
        .padding(.vertical, 7)
        .aoiGlass(radius: 26, interactive: true)
    }
}

private struct SidebarDropletShape: Shape {
    func path(in rect: CGRect) -> Path {
        let radius = rect.height * 0.42
        let middle = rect.midY
        var path = Path()
        path.move(to: CGPoint(x: radius, y: 0.5))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - radius, y: 0.5), control: CGPoint(x: rect.midX, y: -1))
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: middle - 8),
            control1: CGPoint(x: rect.maxX - 1, y: 2),
            control2: CGPoint(x: rect.maxX, y: middle - 24)
        )
        path.addQuadCurve(to: CGPoint(x: rect.maxX + 2, y: middle + 1), control: CGPoint(x: rect.maxX + 4, y: middle - 2))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: middle + 9), control: CGPoint(x: rect.maxX + 4, y: middle + 5))
        path.addCurve(
            to: CGPoint(x: rect.maxX - radius, y: rect.maxY - 0.5),
            control1: CGPoint(x: rect.maxX, y: middle + 25),
            control2: CGPoint(x: rect.maxX - 1, y: rect.maxY - 2)
        )
        path.addQuadCurve(to: CGPoint(x: radius, y: rect.maxY - 0.5), control: CGPoint(x: rect.midX, y: rect.maxY + 1))
        path.addCurve(
            to: CGPoint(x: radius, y: 0.5),
            control1: CGPoint(x: 0, y: rect.maxY - 1),
            control2: CGPoint(x: 0, y: 1)
        )
        path.closeSubpath()
        return path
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
                        Text(line.text)
                            .font(.title3.weight(line.start <= currentTime ? .semibold : .regular))
                            .foregroundStyle(line.start <= currentTime ? AppSettings.shared.accentTint : .secondary)
                            .multilineTextAlignment(.center)
                            .id(line.id)
                    }
                }
                .padding(.vertical, 34)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: currentTime) { _, value in
                if let line = lines.last(where: { $0.start <= value }) {
                    withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(line.id, anchor: .center) }
                }
            }
        }
    }
}

struct QueueView: View {
    @ObservedObject var player = Player.shared
    var body: some View {
        NavigationStack {
            List(Array(player.queue.enumerated()), id: \.element.id) { index, item in
                TrackRow(item: item, index: index, isCurrent: index == player.queuePosition) {
                    player.jumpToQueue(index: index)
                }
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(AoiBackgroundView(imageData: AppSettings.shared.backgroundData))
            .navigationTitle(AoiStrings.value("queue"))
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
                    Button {
                        Task { try? await player.addSong(item, to: playlist.id); dismiss() }
                    } label: { Label(playlist.title, systemImage: "music.note.list") }
                }
            }
            .scrollContentBackground(.hidden)
            .background(AoiBackgroundView(imageData: AppSettings.shared.backgroundData))
            .navigationTitle(AoiStrings.value("addToPlaylist"))
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(AoiStrings.value("done")) { dismiss() } } }
            .alert(AoiStrings.value("createPlaylist"), isPresented: $creating) {
                TextField(AoiStrings.value("playlistName"), text: $name)
                Button(AoiStrings.value("create")) {
                    Task {
                        if let id = try? await APIClient.shared.createPlaylist(name: name), !id.isEmpty {
                            try? await APIClient.shared.addSongs([item.id], to: id)
                        }
                        await player.refreshLibrary()
                        dismiss()
                    }
                }
                Button(AoiStrings.value("cancel"), role: .cancel) {}
            }
        }
        .presentationBackground(.ultraThinMaterial)
    }
}

struct VolumeControlView: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.showsRouteButton = false
        return view
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

struct AirPlayRouteView: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView(frame: .zero)
        view.activeTintColor = UIColor(AppSettings.shared.accentTint)
        view.tintColor = .secondaryLabel
        return view
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

struct GlassContainer<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { content.padding(14).aoiGlass(radius: 22, interactive: false) }
}

struct SongRecommendationCard: View {
    let item: MusicItem
    var onPlay: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(url: item.artworkURL, size: 58, cornerRadius: 10)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(item.artistName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button(action: onPlay) {
                Image(systemName: "play.fill")
                    .padding(11)
                    .background(AppSettings.shared.accentTint.opacity(0.16), in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .aoiGlass(radius: 17, interactive: true)
    }
}
