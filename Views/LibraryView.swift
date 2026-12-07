import SwiftUI

struct LibraryView: View {
    @ObservedObject var player = Player.shared
    @State private var showFavorites = false
    @State private var showCreate = false
    @State private var playlistName = ""
    var onSelect: (MusicItem) -> Void

    private let rows = [GridItem(.fixed(92)), GridItem(.fixed(92)), GridItem(.fixed(92))]

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 21) {
                HStack {
                    Text(AoiStrings.value("libraryTitle")).font(.largeTitle.bold())
                    Spacer()
                    Button { showFavorites = true } label: {
                        Label(AoiStrings.value("favorites"), systemImage: "heart.fill")
                            .foregroundStyle(AppSettings.shared.accentTint)
                            .padding(.horizontal, 12).padding(.vertical, 9)
                            .aoiGlass(radius: 17)
                    }
                    .buttonStyle(.plain)
                    Button { showCreate = true } label: {
                        Image(systemName: "plus").font(.headline).frame(width: 38, height: 38).aoiGlass(radius: 14)
                    }
                    .buttonStyle(.plain)
                }

                gridSection(
                    title: AoiStrings.value("playlists"),
                    items: player.libraryPlaylists,
                    emptyKey: "libraryPlaylistEmpty",
                    icon: "music.note.list",
                    onDelete: { item in
                        Task {
                            do {
                                try await APIClient.shared.deletePlaylist(item.id)
                                await player.refreshLibrary()
                            } catch { EngineBridge.shared.appendLog("playlist delete failed: \(error.localizedDescription)") }
                        }
                    }
                ) { onSelect($0) }

                gridSection(
                    title: AoiStrings.value("songs"),
                    items: player.librarySongs,
                    emptyKey: "librarySongsEmpty",
                    icon: "music.note"
                ) { item in
                    let index = player.librarySongs.firstIndex(of: item) ?? 0
                    player.playSongs(player.librarySongs, startIndex: index)
                }

                gridSection(
                    title: AoiStrings.value("artists"),
                    items: player.libraryArtists,
                    emptyKey: "libraryArtistsEmpty",
                    icon: "person.2"
                ) { onSelect($0) }
            }
            .padding(16)
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showFavorites) {
            FavoritesView().presentationBackground(.ultraThinMaterial)
        }
        .alert(AoiStrings.value("createPlaylist"), isPresented: $showCreate) {
            TextField(AoiStrings.value("playlistName"), text: $playlistName)
            Button(AoiStrings.value("create")) {
                Task {
                    do {
                        _ = try await APIClient.shared.createPlaylist(name: playlistName)
                        playlistName = ""
                        await player.refreshLibrary()
                    } catch { EngineBridge.shared.appendLog(error.localizedDescription) }
                }
            }
            Button(AoiStrings.value("cancel"), role: .cancel) {}
        }
        .task { await player.refreshLibrary() }
    }

    @ViewBuilder
    private func gridSection(
        title: String,
        items: [MusicItem],
        emptyKey: String,
        icon: String,
        onDelete: ((MusicItem) -> Void)? = nil,
        onTap: @escaping (MusicItem) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text(title).font(.title2.bold())
                Spacer()
                Text("\(items.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            if items.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: icon).foregroundStyle(AppSettings.shared.accentTint)
                    Text(AoiStrings.value(emptyKey)).font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(15)
                .aoiGlass(radius: 18, interactive: false)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHGrid(rows: rows, alignment: .top, spacing: 10) {
                        ForEach(items) { item in
                            LibraryItemCard(item: item, onTap: { onTap(item) }, onDelete: onDelete.map { delete in { delete(item) } })
                        }
                    }
                    .frame(height: 296)
                    .padding(.vertical, 3)
                }
            }
        }
    }
}

private struct LibraryItemCard: View {
    let item: MusicItem
    var onTap: () -> Void
    var onDelete: (() -> Void)? = nil
    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 10) {
                ArtworkView(url: item.artworkURL, size: 68, cornerRadius: 10)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    Text(item.artistName.isEmpty ? AoiStrings.value(item.type.contains("playlist") ? "playlist" : "songs") : item.artistName)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(width: 104, alignment: .leading)
                if let onDelete {
                    Menu {
                        Button(role: .destructive, action: onDelete) {
                            Label(AoiStrings.value("deletePlaylist"), systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis").font(.caption).foregroundStyle(.secondary).frame(width: 24, height: 30)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
            .frame(width: 194, height: 86, alignment: .leading)
            .aoiGlass(radius: 16, interactive: true)
        }
        .buttonStyle(.plain)
        .musicItemContextMenu(item)
    }
}
