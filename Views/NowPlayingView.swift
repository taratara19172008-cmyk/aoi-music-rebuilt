import SwiftUI
import UIKit

struct NowPlayingView: View {
    @ObservedObject var player = Player.shared
    var onDismiss: () -> Void
    @State private var slider = 0.0
    @State private var editing = false
    @State private var seekPending = false
    @State private var seekGestureID: UUID? = nil
    @State private var showQueue = false
    @State private var showLyrics = false
    @State private var showShare = false
    @State private var lyrics: [LyricsLine] = []
    @State private var lyricsLoading = false
    @State private var coverTint = AppSettings.shared.accentTint
    private var item: MusicItem? { player.currentItem }

    var body: some View {
        ZStack {
            if let item {
                VStack(spacing: 0) {
                    // This content stays inside the system-provided container
                    // safe area. The fixed header is outside the scrolling area.
                    header
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .padding(.top, 4)
                        .zIndex(1)

                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 22) {
                            hero(item)
                                .frame(height: 330)
                                .padding(.horizontal, 22)
                                .padding(.top, 12)
                                .musicItemContextMenu(item)
                            metadata(item)
                            progressControl
                            controls
                            extras
                        }
                        .padding(.bottom, 40)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                ContentUnavailableView(AoiStrings.value("noPlaying"), systemImage: "music.note", description: Text(AoiStrings.value("noPlayingDetail")))
            }
        }
        // Full-screen artwork and color treatment are background-only. They
        // extend beneath system bars without expanding or hit-testing the
        // safe-area-bounded player content above.
        .background {
            ZStack {
                Color(uiColor: .systemBackground)
                nowPlayingBackdrop
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
        .task(id: item?.id) { await updateCoverPalette(for: item) }
        .sheet(isPresented: $showQueue) { QueueView().presentationDetents([.medium, .large]).presentationBackground(.ultraThinMaterial) }
        .sheet(isPresented: $showLyrics) {
            NavigationStack {
                Group {
                    if lyricsLoading { ProgressView() }
                    else if lyrics.isEmpty {
                        ContentUnavailableView(AoiStrings.value("noLyrics"), systemImage: "text.quote")
                    } else {
                        LyricsView(lines: lyrics, currentTime: player.progress)
                    }
                }
                .navigationTitle(AoiStrings.value("lyrics"))
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(AoiStrings.value("done")) { showLyrics = false } } }
            }
            .presentationDetents([.medium, .large])
            .presentationBackground(.ultraThinMaterial)
        }
        .sheet(isPresented: $showShare) {
            if let item { ShareSheet(items: ShareService.payload(for: item)).presentationDetents([.medium]).presentationBackground(.ultraThinMaterial) }
        }
        .onChange(of: player.progress) { _, value in
            if !editing && !seekPending { slider = value }
        }
        .onChange(of: player.seekCompletionToken) { _, _ in
            // Keep the user's target on screen until the engine acknowledges
            // the seek or reports that no MusicKit seek method is available.
            // An earlier seek completion must not overwrite a newer drag.
            if seekPending {
                seekPending = false
                if !editing { slider = player.progress }
                player.setProgressInterpolationFrozen(false, reason: "seekCompleted")
            }
        }
        .onDisappear {
            player.setProgressInterpolationFrozen(false, reason: "nowPlayingDismissed")
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 55).onEnded { value in
                if value.translation.height > 120 && abs(value.translation.width) < 100 {
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) { onDismiss() }
                }
            }
        )
        .transition(.opacity)
    }

    private var nowPlayingBackdrop: some View {
        ZStack {
            LinearGradient(
                colors: [coverTint.opacity(0.56), coverTint.opacity(0.30), Color(uiColor: .systemBackground), coverTint.opacity(0.24)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Circle()
                .fill(coverTint.opacity(0.30))
                .frame(width: 330, height: 330)
                .blur(radius: 85)
                .offset(x: 145, y: -280)
            Circle()
                .fill(coverTint.opacity(0.20))
                .frame(width: 270, height: 270)
                .blur(radius: 80)
                .offset(x: -150, y: 320)
            Rectangle().fill(.ultraThinMaterial).opacity(0.42)
        }
        .overlay(alignment: .top) {
            LinearGradient(colors: [.white.opacity(0.22), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 190)
        }
        .ignoresSafeArea()
    }

    private func updateCoverPalette(for item: MusicItem?) async {
        coverTint = AppSettings.shared.accentTint
        guard let url = item?.artworkURL else { return }
        do {
            if let cached = ArtworkLoader.cache.object(forKey: url as NSURL), let sampled = ArtworkColorSampler.sample(cached) {
                withAnimation(.easeInOut(duration: 0.35)) { coverTint = Color(uiColor: sampled) }
                return
            }
            let (data, _) = try await URLSession.shared.data(from: url)
            guard !Task.isCancelled, let image = UIImage(data: data) else { return }
            ArtworkLoader.cache.setObject(image, forKey: url as NSURL)
            if let sampled = ArtworkColorSampler.sample(image) {
                withAnimation(.easeInOut(duration: 0.45)) { coverTint = Color(uiColor: sampled) }
            }
        } catch {
            EngineBridge.shared.appendLog("now playing cover palette load failed: \(error.localizedDescription)")
        }
    }

    private var header: some View {
        HStack {
            Button(action: onDismiss) {
                Image(systemName: "chevron.down").font(.title3.weight(.semibold)).frame(width: 44, height: 44)
            }
            Spacer()
            Text(AoiStrings.value("nowPlaying")).font(.subheadline.weight(.semibold))
            Spacer()
            Menu {
                Button { showShare = true } label: { Label(AoiStrings.value("share"), systemImage: "square.and.arrow.up") }
                Button { showQueue = true } label: { Label(AoiStrings.value("queue"), systemImage: "list.bullet") }
            } label: {
                Image(systemName: "ellipsis").font(.title3).frame(width: 44, height: 44)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 3)
        .aoiGlass(radius: 20, interactive: true)
        .padding(.horizontal, 12)
        .padding(.top, 5)
    }

    private func hero(_ item: MusicItem) -> some View {
        ZStack {
            // Static artwork remains the base layer even when motion art is enabled.
            ArtworkView(url: item.artworkURL, cornerRadius: 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if AppSettings.shared.showMotionArtwork {
                MotionArtworkView(item: item, fallback: item.artworkURL)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .opacity(0.96)
            }
            // Only the narrow top and bottom strips are blurred. The center of
            // the cover remains sharp and is not washed over by a full-image blur.
            ArtworkView(url: item.artworkURL, cornerRadius: 0)
                .blur(radius: 17)
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .white, location: 0),
                            .init(color: .white, location: 0.055),
                            .init(color: .clear, location: 0.145),
                            .init(color: .clear, location: 0.855),
                            .init(color: .white, location: 0.945),
                            .init(color: .white, location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(0.28), lineWidth: 1))
        .shadow(color: coverTint.opacity(0.20), radius: 24, y: 12)
    }

    private func metadata(_ item: MusicItem) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 5) {
                Button {
                    // The song title opens its containing album, retaining the
                    // song identity in the now-playing header.
                    Task { await openRelated(type: "albums", title: item.albumName) }
                } label: {
                    Text(item.title).font(.title2.bold()).lineLimit(2).multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)
                .disabled(item.albumName.isEmpty)

                Button { Task { await openRelated(type: "artists", title: item.artistName) } } label: {
                    Text(item.artistName).font(.headline).foregroundStyle(.secondary).lineLimit(1)
                }
                .buttonStyle(.plain)
                .disabled(item.artistName.isEmpty)

                if !item.albumName.isEmpty {
                    Text(item.albumName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            Button { player.toggleFavorite(item) } label: {
                Image(systemName: player.isFavorite(item) ? "heart.fill" : "heart")
                    .font(.title2)
                    .foregroundStyle(player.isFavorite(item) ? AppSettings.shared.accentTint : .secondary)
                    .frame(width: 46, height: 46)
                    .aoiGlass(radius: 16)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 24)
    }

    private var progressControl: some View {
        VStack(spacing: 7) {
            Slider(
                value: Binding(
                    get: { (editing || seekPending) ? slider : player.progress },
                    set: { slider = $0 }
                ),
                in: 0...max(player.duration, 1),
                onEditingChanged: { value in
                    if value {
                        // A Slider can emit repeated editing callbacks during
                        // SwiftUI updates. Open exactly one commit gate per drag.
                        guard !editing else { return }
                        let gestureID = UUID()
                        seekGestureID = gestureID
                        editing = true
                        seekPending = false
                        player.setProgressInterpolationFrozen(true, reason: "sliderDragBegan")
                        EngineBridge.shared.appendLog("seek slider drag began id=\(gestureID.uuidString)")
                    } else {
                        // A release without a matching active drag is ignored.
                        // This is the single point where the UI may issue a seek.
                        guard editing, let gestureID = seekGestureID else {
                            EngineBridge.shared.appendLog("seek slider duplicate/unmatched release ignored")
                            return
                        }
                        let target = min(max(slider, 0), max(player.duration, 0))
                        editing = false
                        seekGestureID = nil
                        seekPending = true
                        EngineBridge.shared.appendLog("seek slider commit id=\(gestureID.uuidString) target=\(String(format: "%.2f", target))s count=1")
                        player.seek(to: target, requestID: "slider-\(gestureID.uuidString)")
                    }
                }
            )
            .tint(AppSettings.shared.accentTint)
            HStack {
                Text(time((editing || seekPending) ? slider : player.progress))
                Spacer()
                Text(time(player.duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 24)
    }

    private var controls: some View {
        HStack(spacing: 24) {
            Button { player.setShuffle(!player.isShuffled) } label: {
                Image(systemName: "shuffle").font(.title3).foregroundStyle(player.isShuffled ? AppSettings.shared.accentTint : .secondary).frame(width: 42, height: 46).aoiGlass(radius: 15)
            }
            Button { player.previous() } label: {
                Image(systemName: "backward.end.fill").font(.system(size: 25)).frame(width: 44, height: 48).aoiGlass(radius: 16)
            }
            Button { player.togglePlayback() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 28, weight: .bold))
                    .frame(width: 68, height: 68)
                    .background(coverTint.opacity(0.88), in: Circle())
                    .overlay(Circle().stroke(.white.opacity(0.7), lineWidth: 1))
                    .foregroundStyle(.white)
                    .shadow(color: coverTint.opacity(0.35), radius: 14, y: 6)
            }
            .buttonStyle(.plain)
            Button { player.next() } label: {
                Image(systemName: "forward.end.fill").font(.system(size: 25)).frame(width: 44, height: 48).aoiGlass(radius: 16)
            }
            Button { player.setRepeatMode((player.repeatMode + 1) % 3) } label: {
                Image(systemName: player.repeatMode == 2 ? "repeat.1" : "repeat")
                    .font(.title3)
                    .foregroundStyle(player.repeatMode == 0 ? .secondary : AppSettings.shared.accentTint)
                    .frame(width: 42, height: 46)
                    .aoiGlass(radius: 15)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .aoiGlass(radius: 24, interactive: true)
        .padding(.horizontal, 16)
    }

    private var extras: some View {
        HStack(spacing: 16) {
            Button { showQueue = true } label: { Label(AoiStrings.value("queue"), systemImage: "list.bullet") }
            Button {
                lyricsLoading = true
                showLyrics = true
                Task { await loadLyrics() }
            } label: {
                Label(AoiStrings.value("lyrics"), systemImage: "quote.bubble")
            }
            AirPlayRouteView().frame(width: 30, height: 32)
            VolumeControlView().frame(width: 80, height: 32)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .aoiGlass(radius: 20, interactive: true)
        .padding(.horizontal, 22)
    }

    @MainActor
    private func openRelated(type: String, title: String) async {
        guard !title.isEmpty else { return }
        do {
            let category: SearchCategory = type == "artists" ? .artists : .albums
            let candidates = try await APIClient.shared.search(title, category: category, storefront: player.storefront, limit: 10)
            guard let candidate = candidates.first,
                  let resolved = await APIClient.shared.resolveCatalogID(candidate, currentStorefront: player.storefront) else { return }
            player.selectedItemForDetail = resolved
        } catch { EngineBridge.shared.appendLog("related catalog resolve failed: \(error.localizedDescription)") }
    }

    @MainActor
    private func loadLyrics() async {
        guard let item else { return }
        lyricsLoading = true
        defer { lyricsLoading = false }
        do {
            lyrics = try await APIClient.shared.lyrics(for: item, storefront: player.storefront)
        } catch {
            lyrics = []
            EngineBridge.shared.appendLog("lyrics unavailable: \(error.localizedDescription)")
        }
    }

    private func time(_ value: Double) -> String {
        guard value.isFinite else { return "0:00" }
        let seconds = max(0, Int(value))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
