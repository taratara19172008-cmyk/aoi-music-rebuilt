import SwiftUI

struct ArtistView: View {
    let artist: MusicItem
    @State private var songs: [MusicItem] = []
    @State private var albums: [MusicItem] = []
    @State private var loading = true
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ZStack(alignment: .bottomLeading) {
                    MotionArtworkView(item: artist, fallback: artist.artworkURL).frame(height: 270).overlay(LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .center, endPoint: .bottom))
                    Text(artist.title).font(.largeTitle.bold()).foregroundStyle(.white).padding(20)
                }.clipShape(RoundedRectangle(cornerRadius: 24))
                HStack {
                    Button { Player.shared.playSongs(songs) } label: { Label(AoiStrings.value("playPopular"), systemImage: "play.fill").padding(12).background(AppSettings.shared.accentTint, in: Capsule()).foregroundStyle(.white) }
                    Button { Player.shared.toggleFavorite(artist) } label: { Image(systemName: Player.shared.isFavorite(artist) ? "heart.fill" : "heart").padding(12).background(.quaternary, in: Circle()) }
                }
                Text(AoiStrings.value("topSongs")).font(.title2.bold())
                if loading { ProgressView() }
                else { ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in TrackRow(item: song, index: index) { Player.shared.playSongs(songs, startIndex: index) } } }
                Text(AoiStrings.value("albums")).font(.title2.bold())
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) { ForEach(albums) { album in AlbumCard(item: album) { Player.shared.selectedItemForDetail = album } } }
                }
            }.padding(16)
        }.task { await load() }
    }
    @MainActor private func load() async {
        loading = true; defer { loading = false }
        async let top = APIClient.shared.artistTopSongs(artist.id, storefront: Player.shared.storefront)
        async let disc = APIClient.shared.artistAlbums(artist.id, storefront: Player.shared.storefront)
        songs = (try? await top) ?? []
        albums = (try? await disc) ?? []
    }
}
