import SwiftUI

enum AppTab: String, CaseIterable, Identifiable {
    case home, search, radio, library, settings
    var id: String { rawValue }
    var title: String { AoiStrings.value(rawValue) }
    var symbol: String {
        switch self {
        case .home: return "house.fill"
        case .search: return "magnifyingglass"
        case .radio: return "dot.radiowaves.left.and.right"
        case .library: return "square.stack.fill"
        case .settings: return "slider.horizontal.3"
        }
    }
}

struct RootView: View {
    @ObservedObject var player = Player.shared
    @ObservedObject var settings = AppSettings.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var selection: AppTab = .home
    @State private var searchQuery = ""
    @State private var showFavorites = false

    var body: some View {
        ZStack {
            AoiBackgroundView(imageData: settings.backgroundData)

            HStack(spacing: 9) {
                SidebarView(selection: $selection, showFavorites: $showFavorites)
                    .padding(.vertical, 7)
                VStack(spacing: 10) {
                    Group {
                        switch selection {
                        case .home: HomeView { select($0) }
                        case .search: SearchView(query: $searchQuery) { select($0) }
                        case .radio: RadioView()
                        case .library: LibraryView { player.selectedItemForDetail = $0 }
                        case .settings: SettingsView()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if player.currentItem != nil {
                        MiniPlayerView()
                            .padding(.horizontal, 8)
                            .padding(.bottom, 5)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4)

            HiddenEngineHost(bridge: EngineBridge.shared)
                .ignoresSafeArea()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(1)
                .accessibilityHidden(true)

            if player.showNowPlaying {
                NowPlayingView { player.showNowPlaying = false }
                    .transition(.asymmetric(insertion: .move(edge: .bottom), removal: .opacity))
                    .zIndex(20)
            }
        }
        .tint(Color.primary)
        .animation(.spring(response: 0.42, dampingFraction: 0.9), value: player.showNowPlaying)
        .sheet(item: $player.selectedItemForDetail) { item in
            NavigationStack {
                if item.type.contains("artist") { ArtistView(artist: item) }
                else { CollectionView(item: item) }
            }
            .presentationBackground(.ultraThinMaterial)
        }
        .sheet(isPresented: $player.showAIChat) {
            AIChatView().presentationBackground(.ultraThinMaterial)
        }
        .sheet(isPresented: $showFavorites) {
            FavoritesView().presentationBackground(.ultraThinMaterial)
        }
        .onAppear {
            EngineBridge.shared.start()
            EngineBridge.shared.authState()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                EngineBridge.shared.notifyForeground(true)
                Task { _ = await EngineBridge.shared.ensureAlive() }
            case .inactive, .background:
                EngineBridge.shared.notifyForeground(false)
            @unknown default: break
            }
        }
    }

    private func select(_ item: MusicItem) {
        if item.isPlayableSong { player.playSongs([item]) }
        else { player.selectedItemForDetail = item }
    }
}
