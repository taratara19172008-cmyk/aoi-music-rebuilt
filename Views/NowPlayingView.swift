import SwiftUI

struct NowPlayingView: View {
    @ObservedObject var player = Player.shared
    var onDismiss: () -> Void
    @State private var slider = 0.0
    @State private var editing = false
    @State private var showQueue = false
    @State private var showLyrics = false
    @State private var showShare = false
    @State private var lyrics: [LyricsLine] = []
    @State private var lyricsLoading = false
    @State private var lyricsError: String?
    private var item: MusicItem? { player.currentItem }

    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground).ignoresSafeArea()
            if let item {
                VStack(spacing: 0) {
                    header
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 22) {
                            hero(item).frame(height: 330).padding(.horizontal, 22).padding(.top, 12)
                            metadata(item)
                            progressControl
                            controls
                            extras
                        }.padding(.bottom, 40)
                    }
                }
            } else {
                ContentUnavailableView(AoiStrings.value("noPlaying"), systemImage: "music.note", description: Text(AoiStrings.value("noPlayingDetail")))
            }
        }
        .sheet(isPresented: $showQueue) { QueueView().presentationDetents([.medium, .large]) }
        .sheet(isPresented: $showLyrics) {
            NavigationStack {
                Group {
                    if lyricsLoading { ProgressView() }
                    else if lyrics.isEmpty { ContentUnavailableView(AoiStrings.value("noLyrics"), systemImage: "text.quote", description: Text(lyricsError ?? AoiStrings.value("lyricsUnavailable"))) }
                    else { LyricsView(lines: lyrics, currentTime: player.progress) }
                }.navigationTitle(AoiStrings.value("lyrics")).toolbar { ToolbarItem(placement: .topBarTrailing) { Button(AoiStrings.value("done")) { showLyrics = false } } }
            }.presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showShare) { if let item { ShareSheet(items: ShareService.payload(for: item)).presentationDetents([.medium]) } }
        .onChange(of: player.progress) { _, value in if !editing { slider = value } }
        .simultaneousGesture(DragGesture(minimumDistance: 55).onEnded { value in
            if value.translation.height > 120 && abs(value.translation.width) < 100 {
                withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) { onDismiss() }
            }
        })
    }

    private var header: some View {
        HStack {
            Button(action: onDismiss) { Image(systemName: "chevron.down").font(.title3.weight(.semibold)).frame(width: 44, height: 44) }
            Spacer()
            Text(AoiStrings.value("nowPlaying")).font(.subheadline.weight(.semibold))
            Spacer()
            Menu {
                Button { showShare = true } label: { Label(AoiStrings.value("share"), systemImage: "square.and.arrow.up") }
                Button { showQueue = true } label: { Label(AoiStrings.value("queue"), systemImage: "list.bullet") }
            } label: { Image(systemName: "ellipsis").font(.title3).frame(width: 44, height: 44) }
        }.padding(.horizontal, 14)
    }

    private func hero(_ item: MusicItem) -> some View {
        ZStack {
            ArtworkView(url: item.artworkURL, cornerRadius: 24)
            if AppSettings.shared.showMotionArtwork {
                MotionArtworkView(item: item, fallback: item.artworkURL).clipShape(RoundedRectangle(cornerRadius: 24)).opacity(0.96)
            }
            ArtworkView(url: item.artworkURL, cornerRadius: 0)
                .blur(radius: 16)
                .mask(LinearGradient(stops: [.init(color: .white, location: 0), .init(color: .white, location: 0.07), .init(color: .clear, location: 0.19), .init(color: .clear, location: 0.81), .init(color: .white, location: 0.93), .init(color: .white, location: 1)], startPoint: .top, endPoint: .bottom))
                .allowsHitTesting(false)
        }.clipShape(RoundedRectangle(cornerRadius: 24)).background(.quaternary, in: RoundedRectangle(cornerRadius: 24))
    }

    private func metadata(_ item: MusicItem) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 5) {
                Button { Task { await openRelated(type: "albums", title: item.albumName) } } label: { Text(item.title).font(.title2.bold()).lineLimit(2).multilineTextAlignment(.leading) }.buttonStyle(.plain).disabled(item.albumName.isEmpty)
                Button { Task { await openRelated(type: "artists", title: item.artistName) } } label: { Text(item.artistName).font(.headline).foregroundStyle(.secondary).lineLimit(1) }.buttonStyle(.plain).disabled(item.artistName.isEmpty)
                if !item.albumName.isEmpty { Text(item.albumName).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer()
            Button { player.toggleFavorite(item) } label: { Image(systemName: player.isFavorite(item) ? "heart.fill" : "heart").font(.title2).foregroundStyle(player.isFavorite(item) ? AppSettings.shared.accentTint : .secondary).frame(width: 44, height: 44) }
        }.padding(.horizontal, 24)
    }

    private var progressControl: some View {
        VStack(spacing: 7) {
            Slider(value: Binding(get: { editing ? slider : player.progress }, set: { slider = $0 }), in: 0...max(player.duration, 1), onEditingChanged: { value in editing = value; if !value { player.seek(to: slider) } }).tint(AppSettings.shared.accentTint)
            HStack { Text(time(editing ? slider : player.progress)); Spacer(); Text(time(player.duration)) }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }.padding(.horizontal, 24)
    }

    private var controls: some View {
        HStack(spacing: 28) {
            Button { player.setShuffle(!player.isShuffled) } label: { Image(systemName: "shuffle").font(.title3).foregroundStyle(player.isShuffled ? AppSettings.shared.accentTint : .secondary) }
            Button { player.previous() } label: { Image(systemName: "backward.end.fill").font(.system(size: 28)) }
            Button { player.togglePlayback() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 28, weight: .bold)).frame(width: 68, height: 68).background(.primary, in: Circle()).foregroundStyle(Color(uiColor: .systemBackground))
            }
            Button { player.next() } label: { Image(systemName: "forward.end.fill").font(.system(size: 28)) }
            Button { player.setRepeatMode((player.repeatMode + 1) % 3) } label: { Image(systemName: player.repeatMode == 2 ? "repeat.1" : "repeat").font(.title3).foregroundStyle(player.repeatMode == 0 ? .secondary : AppSettings.shared.accentTint) }
        }.padding(.vertical, 4)
    }

    private var extras: some View {
        HStack(spacing: 20) {
            Button { showQueue = true } label: { Label(AoiStrings.value("queue"), systemImage: "list.bullet") }
            Button { Task { await loadLyrics() }; showLyrics = true } label: { Label(AoiStrings.value("lyrics"), systemImage: "quote.bubble") }
            AirPlayRouteView().frame(width: 30, height: 32)
            VolumeControlView().frame(width: 80, height: 32)
        }.font(.caption).foregroundStyle(.secondary)
    }

    @MainActor private func openRelated(type: String, title: String) async {
        guard !title.isEmpty else { return }
        do {
            let category: SearchCategory = type == "artists" ? .artists : .albums
            let candidates = try await APIClient.shared.search(title, category: category, storefront: player.storefront, limit: 10)
            guard let candidate = candidates.first, let resolved = await APIClient.shared.resolveCatalogID(candidate, currentStorefront: player.storefront) else { return }
            player.selectedItemForDetail = resolved
        } catch { EngineBridge.shared.appendLog("related catalog resolve failed: \(error.localizedDescription)") }
    }
    @MainActor private func loadLyrics() async {
        guard let item else { return }
        lyricsLoading = true; lyricsError = nil; defer { lyricsLoading = false }
        do { lyrics = try await APIClient.shared.lyrics(for: item, storefront: player.storefront) }
        catch { lyrics = []; lyricsError = error.localizedDescription }
    }
    private func time(_ value: Double) -> String {
        guard value.isFinite else { return "0:00" }
        let s = max(0, Int(value))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
