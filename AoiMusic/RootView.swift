import SwiftUI
import UIKit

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

            KeyboardRegionFixer()
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            if selection == .search {
                SearchFieldView(text: $searchQuery)
                    .padding(.leading, 78)
                    .padding(.trailing, 14)
                    .padding(.top, 10)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .zIndex(8)
            }

            if player.showNowPlaying {
                NowPlayingView { player.showNowPlaying = false }
                    .transition(.asymmetric(insertion: .move(edge: .bottom), removal: .opacity))
                    .zIndex(20)
            }
        }
        .tint(settings.accentTint)
        .ignoresSafeArea(.keyboard, edges: .bottom)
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

struct KeyboardRegionFixer: View {
    var body: some View {
        GeometryReader { proxy in
            Color.clear.preference(key: KeyboardGeometryPreference.self, value: proxy.safeAreaInsets)
        }
        .onPreferenceChange(KeyboardGeometryPreference.self) { insets in
            let signature = "safeArea top=\(Int(insets.top)) bottom=\(Int(insets.bottom))"
            if KeyboardGeometryLogger.last != signature {
                KeyboardGeometryLogger.last = signature
                EngineBridge.shared.appendLog("KeyboardRegionFixer \(signature)")
            }
        }
    }
}

private struct KeyboardGeometryPreference: PreferenceKey {
    static var defaultValue = EdgeInsets()
    static func reduce(value: inout EdgeInsets, nextValue: () -> EdgeInsets) { value = nextValue() }
}

private enum KeyboardGeometryLogger { static var last = "" }
