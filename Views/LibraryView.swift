import SwiftUI

struct LibraryView: View {
    @ObservedObject var player = Player.shared
    @State private var section: LibrarySection = .playlists
    @State private var showFavorites = false
    @State private var showCreate = false
    @State private var playlistName = ""
    var onSelect: (MusicItem) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(AoiStrings.value("libraryTitle")).font(.largeTitle.bold())
                Spacer()
                Button { showFavorites = true } label: { Label(AoiStrings.value("favorites"), systemImage: "heart.fill") }.foregroundStyle(AppSettings.shared.accentTint)
            }
            Picker(AoiStrings.value("libraryTitle"), selection: $section) { ForEach(LibrarySection.allCases) { Text($0.displayName).tag($0) } }.pickerStyle(.segmented)
            Group {
                switch section {
                case .playlists:
                    if player.libraryPlaylists.isEmpty { empty("libraryPlaylistEmpty", icon: "music.note.list") }
                    else {
                        List(player.libraryPlaylists) { item in
                            TrackRow(item: item) { onSelect(item) }
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) { Task { try? await APIClient.shared.deletePlaylist(item.id); await player.refreshLibrary() } } label: { Label(AoiStrings.value("deletePlaylist"), systemImage: "trash") }
                                }
                        }.listStyle(.plain).scrollContentBackground(.hidden)
                    }
                case .songs:
                    if player.librarySongs.isEmpty { empty("librarySongsEmpty", icon: "music.note") }
                    else { List(player.librarySongs) { item in TrackRow(item: item) { player.playSongs(player.librarySongs, startIndex: player.librarySongs.firstIndex(of: item) ?? 0) } }.listStyle(.plain).scrollContentBackground(.hidden) }
                case .artists:
                    if player.libraryArtists.isEmpty { empty("libraryArtistsEmpty", icon: "person.2") }
                    else { List(player.libraryArtists) { item in TrackRow(item: item) { onSelect(item) } }.listStyle(.plain).scrollContentBackground(.hidden) }
                }
            }
        }.padding(16)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { showCreate = true } label: { Image(systemName: "plus") } } }
        .sheet(isPresented: $showFavorites) { FavoritesView() }
        .alert(AoiStrings.value("createPlaylist"), isPresented: $showCreate) {
            TextField(AoiStrings.value("playlistName"), text: $playlistName)
            Button(AoiStrings.value("create")) { Task { do { _ = try await APIClient.shared.createPlaylist(name: playlistName); playlistName = ""; await player.refreshLibrary() } catch { EngineBridge.shared.appendLog(error.localizedDescription) } } }
            Button(AoiStrings.value("cancel"), role: .cancel) {}
        }
    }
    private func empty(_ key: String, icon: String) -> some View { ContentUnavailableView(AoiStrings.value(key), systemImage: icon).frame(maxWidth: .infinity, maxHeight: .infinity) }
}
