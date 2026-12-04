import SwiftUI

struct FavoritesView: View {
    @ObservedObject var player = Player.shared
    @State private var isRefreshing = false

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
                        }
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .refreshable { await refreshRemoteFavorites() }
                }
            }
            .background(AoiBackgroundView(imageData: AppSettings.shared.backgroundData))
            .navigationTitle(AoiStrings.value("favorites"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { Task { await refreshRemoteFavorites() } } label: { Image(systemName: "arrow.clockwise") }
                        .disabled(isRefreshing)
                }
            }
        }
        .task { await refreshRemoteFavorites() }
        .presentationBackground(.ultraThinMaterial)
    }

    @MainActor
    private func refreshRemoteFavorites() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        await player.refreshLibrary()
    }
}
