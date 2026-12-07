import SwiftUI

struct CollectionView: View {
    let item: MusicItem
    @ObservedObject var player = Player.shared
    @State private var tracks: [MusicItem] = []
    @State private var loading = true
    @State private var errorText: String?
    @State private var addSong: MusicItem?
    @State private var showAdd = false
    @State private var showBatchAdd = false
    @State private var showAI = false

    private var isOwnLibraryPlaylist: Bool {
        item.type == "library-playlists" || (item.type.contains("library") && item.type.contains("playlist"))
    }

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
                    .musicItemContextMenu(item)

                    HStack(spacing: 10) {
                        Button { player.playSongs(tracks) } label: {
                            Label(AoiStrings.value("play"), systemImage: "play.fill")
                                .frame(maxWidth: .infinity)
                                .padding(12)
                                .background(AppSettings.shared.accentTint, in: Capsule())
                                .foregroundStyle(.white)
                        }
                        .disabled(tracks.isEmpty)
                        .buttonStyle(.plain)

                        Button { player.toggleFavorite(item) } label: {
                            Label(
                                player.isFavorite(item) ? AoiStrings.value("addedFavorite") : favoriteLabel,
                                systemImage: player.isFavorite(item) ? "heart.fill" : "heart"
                            )
                            .frame(maxWidth: .infinity)
                            .padding(12)
                            .aoiGlass(radius: 20, interactive: true)
                        }
                        .buttonStyle(.plain)

                        if isOwnLibraryPlaylist {
                            Button { showBatchAdd = true } label: {
                                Image(systemName: "plus")
                                    .font(.headline)
                                    .frame(width: 44, height: 44)
                                    .aoiGlass(radius: 22, interactive: true)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(AoiStrings.value("addSongsToPlaylist"))
                        }

                        Button { showAI = true } label: {
                            Image(systemName: "sparkles")
                                .frame(width: 44, height: 44)
                                .aoiGlass(radius: 22, interactive: true)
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
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(24)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                } else if tracks.isEmpty {
                    ContentUnavailableView(
                        AoiStrings.value("noSongs"),
                        systemImage: "music.note.list",
                        description: Text(errorText ?? AoiStrings.value("listUnavailable"))
                    )
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { index, song in
                        TrackRow(
                            item: song,
                            index: index,
                            onAddToPlaylist: { addSong = song; showAdd = true },
                            onTap: { player.playSongs(tracks, startIndex: index) }
                        )
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            if isOwnLibraryPlaylist {
                                Button(role: .destructive) {
                                    Task {
                                        do {
                                            try await player.deleteSong(song, from: item.id)
                                            tracks.removeAll { $0.id == song.id }
                                        } catch {
                                            EngineBridge.shared.appendLog("playlist track delete failed: \(error.localizedDescription)")
                                        }
                                    }
                                } label: {
                                    Label(AoiStrings.value("delete"), systemImage: "trash")
                                }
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
            if let addSong {
                AddToPlaylistSheet(item: addSong).presentationBackground(.ultraThinMaterial)
            }
        }
        .sheet(isPresented: $showBatchAdd) {
            if isOwnLibraryPlaylist {
                AddSongsToPlaylistSheet(playlistID: item.id) {
                    Task { await loadTracks() }
                }
                .presentationDetents([.large])
                .presentationBackground(.ultraThinMaterial)
            }
        }
        .sheet(isPresented: $showAI) {
            AIChatView(seedPrompt: "\(AoiStrings.value("similarStyle")) · \(item.title)")
                .presentationBackground(.ultraThinMaterial)
        }
    }

    private var favoriteLabel: String {
        item.type.contains("playlist") ? AoiStrings.value("addFavoritePlaylist") : AoiStrings.value("addFavorite")
    }

    @MainActor
    private func loadTracks() async {
        loading = true
        errorText = nil
        defer { loading = false }
        do {
            if item.type == "albums" {
                tracks = try await APIClient.shared.albumTracks(item.id, storefront: player.storefront)
            } else if item.type.contains("library") && item.type.contains("playlist") {
                tracks = try await APIClient.shared.playlistTracks(item.id)
            } else if item.type.contains("playlist") {
                tracks = try await APIClient.shared.catalogPlaylistTracks(item.id, storefront: player.storefront)
            } else {
                tracks = []
            }
        } catch {
            tracks = []
            errorText = error.localizedDescription
        }
    }
}

private struct AddSongsToPlaylistSheet: View {
    private enum Source: String, CaseIterable, Identifiable {
        case library, catalog
        var id: String { rawValue }
        var title: String {
            switch self {
            case .library: return AoiStrings.value("chooseLibrarySongs")
            case .catalog: return AoiStrings.value("searchCatalogSongs")
            }
        }
    }

    let playlistID: String
    var onAdded: () -> Void

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var player = Player.shared
    @State private var source: Source = .library
    @State private var query = ""
    @State private var catalogResults: [MusicItem] = []
    @State private var selectedItems: [String: MusicItem] = [:]
    @State private var searching = false
    @State private var adding = false
    @State private var errorText: String?

    private var filteredLibrarySongs: [MusicItem] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return player.librarySongs }
        return player.librarySongs.filter {
            $0.title.localizedCaseInsensitiveContains(term)
                || $0.artistName.localizedCaseInsensitiveContains(term)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                Picker(AoiStrings.value("addSongsToPlaylist"), selection: $source) {
                    ForEach(Source.allCases) { value in Text(value.title).tag(value) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 14)

                if source == .catalog {
                    HStack(spacing: 8) {
                        TextField(AoiStrings.value("searchPlaceholder"), text: $query)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(11)
                            .aoiGlass(radius: 14, interactive: false)
                        Button {
                            Task { await searchCatalog() }
                        } label: {
                            Image(systemName: "magnifyingglass")
                                .frame(width: 42, height: 42)
                                .aoiGlass(radius: 14, interactive: true)
                        }
                        .buttonStyle(.plain)
                        .disabled(searching || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(.horizontal, 14)
                } else {
                    TextField(AoiStrings.value("searchPlaceholder"), text: $query)
                        .padding(11)
                        .aoiGlass(radius: 14, interactive: false)
                        .padding(.horizontal, 14)
                }

                if let errorText {
                    Text(errorText).font(.caption).foregroundStyle(.red).padding(.horizontal, 14)
                }

                Group {
                    if source == .library {
                        if filteredLibrarySongs.isEmpty {
                            ContentUnavailableView(AoiStrings.value("noLibrarySongs"), systemImage: "music.note.list")
                        } else {
                            List(filteredLibrarySongs) { song in
                                selectionRow(song)
                            }
                            .listStyle(.plain)
                            .scrollContentBackground(.hidden)
                        }
                    } else if searching {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if catalogResults.isEmpty {
                        ContentUnavailableView(AoiStrings.value("noCatalogSongs"), systemImage: "magnifyingglass")
                    } else {
                        List(catalogResults) { song in
                            selectionRow(song)
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                    }
                }

                HStack {
                    Text("\(AoiStrings.value("selectedCount")): \(selectedItems.count)")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        Task { await addSelected() }
                    } label: {
                        if adding {
                            ProgressView().frame(width: 42, height: 40)
                        } else {
                            Text(AoiStrings.value("addSelected"))
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 16)
                                .frame(height: 40)
                                .background(AppSettings.shared.accentTint, in: Capsule())
                                .foregroundStyle(.white)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(adding || selectedItems.isEmpty)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
            }
            .navigationTitle(AoiStrings.value("addSongsToPlaylist"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(AoiStrings.value("done")) { dismiss() }
                }
            }
            .task(id: source == .catalog ? query : "") {
                guard source == .catalog, query.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 else { return }
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                await searchCatalog()
            }
        }
    }

    @ViewBuilder
    private func selectionRow(_ item: MusicItem) -> some View {
        Button {
            if selectedItems[item.id] != nil {
                selectedItems[item.id] = nil
            } else {
                selectedItems[item.id] = item
            }
        } label: {
            HStack(spacing: 10) {
                ArtworkView(url: item.artworkURL, size: 42, cornerRadius: 7)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).font(.subheadline.weight(.medium)).lineLimit(1)
                    Text(item.artistName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: selectedItems[item.id] == nil ? "circle" : "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(selectedItems[item.id] == nil ? .secondary : AppSettings.shared.accentTint)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .musicItemContextMenu(item)
        .listRowBackground(Color.clear)
    }

    @MainActor
    private func searchCatalog() async {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard term.count >= 2 else { catalogResults = []; return }
        searching = true
        errorText = nil
        defer { searching = false }
        do {
            catalogResults = try await APIClient.shared.search(
                term,
                category: .songs,
                storefront: player.storefront,
                limit: 50
            )
        } catch {
            catalogResults = []
            errorText = error.localizedDescription
        }
    }

    @MainActor
    private func addSelected() async {
        guard !selectedItems.isEmpty else { return }
        adding = true
        errorText = nil
        defer { adding = false }
        do {
            let items = selectedItems.values.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            try await APIClient.shared.addSongs(items, to: playlistID, storefront: player.storefront)
            await player.refreshLibrary()
            onAdded()
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}
