import SwiftUI

struct CollectionView: View {
    let item: MusicItem
    @ObservedObject var player = Player.shared
    @State private var tracks: [MusicItem] = []
    @State private var loading = true
    @State private var errorText: String?
    @State private var addSong: MusicItem?
    @State private var showAdd = false
    @State private var showAI = false

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 16) {
                    ZStack(alignment: .bottomLeading) {
                        MotionArtworkView(item: item, fallback: item.artworkURL)
                            .frame(height: 260)
                            .overlay(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom))
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.type.contains("album") ? AoiStrings.value("album") : AoiStrings.value("playlist")).font(.caption)
                            Text(item.title).font(.title.bold())
                            Text(item.artistName).font(.subheadline)
                        }
                        .foregroundStyle(.white)
                        .padding(18)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 24))
                    .overlay(RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(0.28), lineWidth: 1))
                    .shadow(color: AppSettings.shared.accentTint.opacity(0.18), radius: 18, y: 8)

                    HStack(spacing: 10) {
                        Button { player.playSongs(tracks) } label: {
                            Label(AoiStrings.value("play"), systemImage: "play.fill")
                                .frame(maxWidth: .infinity).padding(12)
                                .background(AppSettings.shared.accentTint, in: Capsule())
                                .foregroundStyle(.white)
                        }
                        .disabled(tracks.isEmpty)
                        .buttonStyle(.plain)
                        .aoiGlass(radius: 22)

                        Button { player.toggleFavorite(item) } label: {
                            Label(player.isFavorite(item) ? AoiStrings.value("addedFavorite") : AoiStrings.value("addFavorite"), systemImage: player.isFavorite(item) ? "heart.fill" : "heart")
                                .frame(maxWidth: .infinity).padding(12)
                                .aoiGlass(radius: 22)
                        }
                        .buttonStyle(.plain)

                        Button { showAI = true } label: {
                            Image(systemName: "sparkles").frame(width: 44, height: 44).aoiGlass(radius: 22)
                        }
                        .buttonStyle(.plain)
                    }
                    Text(AoiStrings.value("songs")).font(.title2.bold())
                }
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }

            Section {
                if loading {
                    ProgressView().frame(maxWidth: .infinity).padding(24).listRowSeparator(.hidden).listRowBackground(Color.clear)
                } else if tracks.isEmpty {
                    ContentUnavailableView(AoiStrings.value("noSongs"), systemImage: "music.note.list", description: Text(errorText ?? AoiStrings.value("listUnavailable")))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                } else {
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { index, song in
                        TrackRow(item: song, index: index, onAddToPlaylist: { addSong = song; showAdd = true }, onTap: { player.playSongs(tracks, startIndex: index) })
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                if item.type.contains("library") && item.type.contains("playlist") {
                                    Button(role: .destructive) {
                                        Task {
                                            try? await player.deleteSong(song, from: item.id)
                                            tracks.removeAll { $0.id == song.id }
                                        }
                                    } label: { Label(AoiStrings.value("delete"), systemImage: "trash") }
                                }
                            }
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(AoiBackgroundView(imageData: AppSettings.shared.backgroundData))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: item.id) { await loadTracks() }
        .sheet(isPresented: $showAdd) {
            if let addSong { AddToPlaylistSheet(item: addSong).presentationBackground(.ultraThinMaterial) }
        }
        .sheet(isPresented: $showAI) {
            AIChatView(seedPrompt: "\(AoiStrings.value("similarStyle")) · \(item.title)")
                .presentationBackground(.ultraThinMaterial)
        }
    }

    @MainActor
    private func loadTracks() async {
        loading = true
        errorText = nil
        defer { loading = false }
        do {
            if item.type == "albums" { tracks = try await APIClient.shared.albumTracks(item.id, storefront: player.storefront) }
            else if item.type.contains("library") && item.type.contains("playlist") { tracks = try await APIClient.shared.playlistTracks(item.id) }
            else if item.type.contains("playlist") { tracks = try await APIClient.shared.catalogPlaylistTracks(item.id, storefront: player.storefront) }
            else { tracks = [] }
        } catch {
            tracks = []
            errorText = error.localizedDescription
        }
    }
}
