import SwiftUI

struct FavoritesView: View {
    @ObservedObject var player = Player.shared
    var body: some View {
        NavigationStack {
            Group {
                if player.favorites.isEmpty {
                    ContentUnavailableView(AoiStrings.value("favoritesEmptyTitle"), systemImage: "heart", description: Text(AoiStrings.value("favoritesEmptyMessage")))
                } else {
                    List(player.favorites) { item in
                        TrackRow(item: item) {
                            if item.isPlayableSong { player.playSongs([item]) }
                            else { player.selectedItemForDetail = item }
                        }.listRowSeparator(.hidden)
                    }.listStyle(.plain)
                }
            }
            .navigationTitle(AoiStrings.value("favorites"))
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { Task { await player.refreshLibrary() } } label: { Image(systemName: "arrow.clockwise") } } }
        }.task { await player.refreshLibrary() }
    }
}
