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
        .musicItemContextMenu(item)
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
        .musicItemContextMenu(item)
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
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(item.artistName.isEmpty ? item.albumName : item.artistName)
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Spacer(minLength: 3)
                    if isCurrent { Image(systemName: "waveform").foregroundStyle(AppSettings.shared.accentTint) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(0)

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
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .musicItemContextMenu(item)
    }
}

struct MusicItemContextMenuModifier: ViewModifier {
    let item: MusicItem
    @ObservedObject private var player = Player.shared
    @State private var showAddToPlaylist = false
    @State private var showShare = false

    private var isSong: Bool { item.isPlayableSong }
    private var canInsertIntoQueue: Bool {
        guard let current = player.currentItem else { return false }
        return !current.type.contains("station")
    }
    private var canShowMenu: Bool {
        item.type.contains("song") || item.type.contains("album") || item.type.contains("playlist") || item.type.contains("artist")
    }

    func body(content: Content) -> some View {
        Group {
            if canShowMenu {
                content
                    .contextMenu {
                        Button { player.playMusicItem(item) } label: {
                            Label(AoiStrings.value("playNow"), systemImage: "play.fill")
                        }
                        if canInsertIntoQueue {
                            Button { player.enqueueMusicItem(item, placement: .next) } label: {
                                Label(AoiStrings.value("playNext"), systemImage: "arrowshape.turn.up.right")
                            }
                            Button { player.enqueueMusicItem(item, placement: .later) } label: {
                                Label(AoiStrings.value("playLater"), systemImage: "list.bullet")
                            }
                            Divider()
                        }
                        Button { showAddToPlaylist = true } label: {
                            Label(AoiStrings.value("addToPlaylist"), systemImage: "text.badge.plus")
                        }
                        Button { player.toggleFavorite(item) } label: {
                            Label(
                                player.isFavorite(item) ? AoiStrings.value("removeFavorite") : AoiStrings.value("addToFavorites"),
                                systemImage: player.isFavorite(item) ? "heart.slash" : "heart"
                            )
                        }
                        Button { showShare = true } label: {
                            Label(AoiStrings.value("share"), systemImage: "square.and.arrow.up")
                        }
                        if isSong {
                            if !item.albumName.isEmpty {
                                Button {
                                    Player.shared.openRelatedItem(type: "albums", title: item.albumName)
                                } label: {
                                    Label(AoiStrings.value("viewAlbum"), systemImage: "square.stack")
                                }
                            }
                            if !item.artistName.isEmpty {
                                Button {
                                    Player.shared.openRelatedItem(type: "artists", title: item.artistName)
                                } label: {
                                    Label(AoiStrings.value("viewArtist"), systemImage: "person.crop.circle")
                                }
                            }
                        }
                    } preview: {
                        MusicItemContextPreview(item: item)
                    }
                    .sheet(isPresented: $showAddToPlaylist) {
                        AddToPlaylistSheet(item: item)
                            .presentationDetents([.medium, .large])
                            .presentationBackground(.ultraThinMaterial)
                    }
                    .sheet(isPresented: $showShare) {
                        ShareSheet(items: ShareService.payload(for: item))
                            .presentationDetents([.medium])
                            .presentationBackground(.ultraThinMaterial)
                    }
            } else {
                content
            }
        }
    }
}

extension View {
    func musicItemContextMenu(_ item: MusicItem) -> some View {
        modifier(MusicItemContextMenuModifier(item: item))
    }
}

private struct MusicItemContextPreview: View {
    let item: MusicItem
    var body: some View {
        HStack(spacing: 13) {
            ArtworkView(url: item.artworkURL, size: 68, cornerRadius: 10)
            VStack(alignment: .leading, spacing: 5) {
                Text(item.title).font(.headline).lineLimit(2)
                Text(item.artistName.isEmpty ? AoiStrings.value(item.type.contains("playlist") ? "playlist" : item.type.contains("artist") ? "artists" : item.type.contains("album") ? "albums" : "songs") : item.artistName)
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                if !item.albumName.isEmpty {
                    Text(item.albumName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(width: 300, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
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
        .clipped()
        .onDisappear {
            animationTask?.cancel()
            animationTask = nil
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { offset = 0 }
        }
    }

    private func measure(container: CGFloat) {
        animationTask?.cancel()
        measuredContainerWidth = container
        let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 15, weight: .medium)]
        textWidth = ceil((text as NSString).size(withAttributes: attributes).width)
        var reset = Transaction()
        reset.disablesAnimations = true
        withTransaction(reset) { offset = 0 }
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
        Group {
            if let item = player.currentItem {
                content.musicItemContextMenu(item)
            } else {
                content
            }
        }
    }

    private var content: some View {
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

    private let itemHeight: CGFloat = 48
    private let itemSpacing: CGFloat = 6
    private let sidebarWidth: CGFloat = 56

    private var itemStride: CGFloat { itemHeight + itemSpacing }
    private var tabAreaHeight: CGFloat {
        itemHeight * CGFloat(AppTab.allCases.count) + itemSpacing * CGFloat(max(AppTab.allCases.count - 1, 0))
    }
    private var maximumIndicatorOffset: CGFloat { max(0, tabAreaHeight - itemHeight) }
    private var selectedIndex: Int { AppTab.allCases.firstIndex(of: selection) ?? 0 }

    var body: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .top) {
                Capsule()
                    .fill(AppSettings.shared.accentTint.opacity(0.115))
                    .overlay(Capsule().stroke(.white.opacity(0.30), lineWidth: 0.9))
                    .frame(width: sidebarWidth - 4, height: itemHeight)
                    .shadow(color: .black.opacity(0.035), radius: 5, x: 0, y: 2)
                    .offset(y: clampedOffset(dragY ?? CGFloat(selectedIndex) * itemStride))
                    .animation(
                        dragging ? nil : .spring(response: 0.39, dampingFraction: 0.70),
                        value: dragY
                    )

                VStack(spacing: itemSpacing) {
                    ForEach(AppTab.allCases) { tab in
                        Button {
                            withAnimation(.spring(response: 0.39, dampingFraction: 0.70)) {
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
                            .foregroundStyle(selection == tab ? .primary : .secondary)
                            .frame(width: sidebarWidth, height: itemHeight)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(width: sidebarWidth, height: tabAreaHeight, alignment: .top)
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .local)
                    .onChanged { value in
                        let index = index(for: value.location.y)
                        // The capsule offset is the finger centre with no animation
                        // during the drag, and is clamped fully inside the tab area.
                        dragY = clampedOffset(value.location.y - itemHeight / 2)
                        dragging = true
                        if selection != AppTab.allCases[index] {
                            selection = AppTab.allCases[index]
                        }
                    }
                    .onEnded { value in
                        let index = index(for: value.location.y)
                        withAnimation(.spring(response: 0.40, dampingFraction: 0.68)) {
                            selection = AppTab.allCases[index]
                            dragY = nil
                            dragging = false
                        }
                    }
            )

            Button {
                showFavorites = true
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "heart.fill").font(.system(size: 18, weight: .medium))
                    Text(AoiStrings.value("favorites")).font(.system(size: 9, weight: .medium))
                }
                .foregroundStyle(.secondary)
                .frame(width: sidebarWidth, height: 50)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 8)
        .frame(width: sidebarWidth + 14)
        // Intrinsic height only: the glass rail wraps five tabs and Favorites.
        // It must never expand to the full height of the screen.
        .aoiGlass(radius: 25, interactive: false)
    }

    private func clampedOffset(_ value: CGFloat) -> CGFloat {
        min(max(value, 0), maximumIndicatorOffset)
    }

    private func index(for y: CGFloat) -> Int {
        let raw = Int(((y - itemHeight / 2) / itemStride).rounded())
        return min(max(raw, 0), AppTab.allCases.count - 1)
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
            List(Array(player.queue.enumerated()), id: \.offset) { index, item in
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
                        Task {
                            do {
                                try await player.addMusicItem(item, to: playlist.id)
                                dismiss()
                            } catch {
                                EngineBridge.shared.appendLog("context menu add-to-playlist failed item=\(item.id): \(error.localizedDescription)")
                            }
                        }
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
                        do {
                            let id = try await APIClient.shared.createPlaylist(name: name)
                            guard !id.isEmpty else { throw APIError.noCatalogMatches }
                            try await player.addMusicItem(item, to: id)
                            dismiss()
                        } catch {
                            EngineBridge.shared.appendLog("context menu create/add playlist failed item=\(item.id): \(error.localizedDescription)")
                        }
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
        .musicItemContextMenu(item)
    }
}
