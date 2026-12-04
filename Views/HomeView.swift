import SwiftUI

struct HomeView: View {
    @ObservedObject var player = Player.shared
    var onSelect: (MusicItem) -> Void

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(AoiStrings.value("welcome")).font(.title3).foregroundStyle(.secondary)
                    Text(AoiStrings.value("slogan")).font(.largeTitle.bold())
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)

                if !player.recentlyPlayed.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(AoiStrings.value("recent")).font(.title2.bold())
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                            ForEach(player.recentlyPlayed.prefix(6)) { item in
                                Button { onSelect(item) } label: {
                                    HStack(spacing: 8) {
                                        ArtworkView(url: item.artworkURL, size: 54, cornerRadius: 9)
                                        Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(8)
                                    .aoiGlass(radius: 15, interactive: true)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                if !player.recommendations.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(AoiStrings.value("recommended")).font(.title2.bold())
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 14) {
                                ForEach(player.recommendations) { item in AlbumCard(item: item) { onSelect(item) } }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text(AoiStrings.value("yourLibrary")).font(.title2.bold())
                    HStack(spacing: 10) {
                        quickTile("playlist", count: player.libraryPlaylists.count, icon: "music.note.list")
                        quickTile("songs", count: player.librarySongs.count, icon: "music.note")
                        quickTile("favorites", count: player.favorites.count, icon: "heart.fill")
                    }
                }

                Button { player.showAIChat = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "sparkles").font(.title2)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(AoiStrings.value("aiRecommendations")).font(.headline)
                            Text(AoiStrings.value("aiDescription")).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                    }
                    .padding(16)
                    .aoiGlass(radius: 21, interactive: true)
                }
                .buttonStyle(.plain)
            }
            .padding(18)
        }
        .task { await player.refreshLibrary() }
    }

    private func quickTile(_ key: String, count: Int, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Image(systemName: icon).font(.title3).foregroundStyle(AppSettings.shared.accentTint)
            Text(AoiStrings.value(key)).font(.caption).foregroundStyle(.secondary)
            Text("\(count)").font(.title2.bold())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .aoiGlass(radius: 17, interactive: false)
    }
}
