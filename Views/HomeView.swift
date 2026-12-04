import SwiftUI

struct HomeView: View {
    @ObservedObject var player = Player.shared
    var onSelect: (MusicItem) -> Void

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 25) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(AoiStrings.value("listenNow"))
                        .font(.largeTitle.bold())
                    Text(AoiStrings.value("slogan"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)

                if !player.isAuthorized {
                    connectPrompt
                } else {
                    if !player.recentlyPlayed.isEmpty {
                        horizontalSection(title: AoiStrings.value("recent"), items: player.recentlyPlayed)
                    }

                    // Preserve the exact server group order and each group's
                    // localized title/reason from /me/recommendations.
                    ForEach(player.recommendationGroups) { group in
                        VStack(alignment: .leading, spacing: 9) {
                            Text(group.title)
                                .font(.title2.bold())
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if let reason = group.reason, !reason.isEmpty {
                                Text(reason)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(alignment: .top, spacing: 14) {
                                    ForEach(group.items) { item in recommendationCard(item) }
                                }
                                .padding(.vertical, 4)
                            }
                        }
                    }

                    if !player.heavyRotation.isEmpty {
                        horizontalSection(title: AoiStrings.value("heavyRotation"), items: player.heavyRotation)
                    }

                    if player.recentlyPlayed.isEmpty && player.recommendationGroups.isEmpty && player.heavyRotation.isEmpty {
                        ContentUnavailableView(
                            AoiStrings.value("noRecommendations"),
                            systemImage: "sparkles",
                            description: Text(AoiStrings.value("searchHint"))
                        )
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    }
                }

                // Utility cards remain below the personalized listening feed.
                Button { player.showAIChat = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "sparkles").font(.title2)
                            .foregroundStyle(AppSettings.shared.accentTint)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(AoiStrings.value("aiRecommendations")).font(.headline)
                            Text(AoiStrings.value("aiDescription"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }
                    .padding(16)
                    .aoiGlass(radius: 21, interactive: true)
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 12) {
                    Text(AoiStrings.value("yourLibrary")).font(.title2.bold())
                    HStack(spacing: 10) {
                        quickTile("playlist", count: player.libraryPlaylists.count, icon: "music.note.list")
                        quickTile("songs", count: player.librarySongs.count, icon: "music.note")
                        quickTile("favorites", count: player.favorites.count, icon: "heart.fill")
                    }
                }
            }
            .padding(18)
        }
        .task { await player.refreshLibrary() }
    }

    private var connectPrompt: some View {
        VStack(spacing: 13) {
            ContentUnavailableView(
                AoiStrings.value("connectForListenNow"),
                systemImage: "person.crop.circle.badge.plus",
                description: Text(AoiStrings.value("connectForListenNowHint"))
            )
            Button {
                player.authorize()
            } label: {
                Label(AoiStrings.value("login"), systemImage: "apple.logo")
                    .padding(.horizontal, 20)
                    .padding(.vertical, 11)
                    .background(AppSettings.shared.accentTint, in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(15)
        .aoiGlass(radius: 22, interactive: false)
    }

    @ViewBuilder
    private func recommendationCard(_ item: MusicItem) -> some View {
        if item.type == "stations" {
            StationCard(station: RadioStation(id: item.id, name: item.title, artworkURL: item.artworkURL, stationURL: item.url)) {
                Player.shared.playStation(RadioStation(id: item.id, name: item.title, artworkURL: item.artworkURL, stationURL: item.url))
            }
            .frame(width: 285)
        } else if item.type.contains("playlist") {
            PlaylistCard(item: item) { onSelect(item) }
        } else if item.isPlayableSong {
            SongRecommendationCard(item: item) { onSelect(item) }
                .frame(width: 285)
        } else {
            AlbumCard(item: item) { onSelect(item) }
        }
    }

    private func horizontalSection(title: String, items: [MusicItem]) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(title).font(.title2.bold())
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(items) { item in recommendationCard(item) }
                }
                .padding(.vertical, 4)
            }
        }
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
