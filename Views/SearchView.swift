import SwiftUI

struct SearchView: View {
    @ObservedObject var player = Player.shared
    @Binding var query: String
    @State private var category: SearchCategory = .all
    @State private var results: [MusicItem] = []
    @State private var isSearching = false
    @State private var errorText: String?
    var onSelect: (MusicItem) -> Void

    var body: some View {
        VStack(spacing: 10) {
            // Keep the search field as a fixed, hit-testable control. It no
            // longer overlays the entire search page and therefore cannot
            // intercept vertical ScrollView gestures below it.
            SearchFieldView(text: $query)
                .padding(.horizontal, 12)
                .padding(.top, 6)

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(SearchCategory.allCases) { value in
                                Button {
                                    category = value
                                    Task { await search() }
                                } label: {
                                    Text(value.displayName)
                                        .font(.subheadline.weight(.medium))
                                        .padding(.horizontal, 15)
                                        .padding(.vertical, 8)
                                        .foregroundStyle(category == value ? AppSettings.shared.accentTint : .primary)
                                        .aoiGlass(radius: 18, interactive: true)
                                        .overlay(Capsule().fill(category == value ? AppSettings.shared.accentTint.opacity(0.10) : .clear))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        if player.searchHistory.isEmpty {
                            ContentUnavailableView(
                                AoiStrings.value("startSearch"),
                                systemImage: "magnifyingglass",
                                description: Text(AoiStrings.value("searchHint"))
                            )
                            .frame(maxWidth: .infinity, minHeight: 170)
                        } else {
                            Text(AoiStrings.value("recentSearches")).font(.headline)
                            ForEach(player.searchHistory) { entry in
                                TrackRow(item: entry.item) { onSelect(entry.item) }
                            }
                        }
                    } else if isSearching {
                        ProgressView(AoiStrings.value("searchPrompt"))
                            .frame(maxWidth: .infinity)
                            .padding(.top, 36)
                    } else if let errorText {
                        ContentUnavailableView(
                            AoiStrings.value("searchFailed"),
                            systemImage: "wifi.exclamationmark",
                            description: Text(errorText)
                        )
                        .frame(maxWidth: .infinity, minHeight: 170)
                    } else if results.isEmpty {
                        ContentUnavailableView.search(text: query)
                            .frame(maxWidth: .infinity, minHeight: 170)
                    } else {
                        ForEach(results) { item in
                            TrackRow(item: item) {
                                player.addSearchHistory(item)
                                onSelect(item)
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 20)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: query) {
            guard query.count >= 2 else {
                results = []
                errorText = nil
                return
            }
            try? await Task.sleep(for: .milliseconds(350))
            if !Task.isCancelled { await search() }
        }
    }

    @MainActor
    private func search() async {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else {
            results = []
            errorText = nil
            return
        }
        isSearching = true
        errorText = nil
        defer { isSearching = false }
        do {
            results = try await APIClient.shared.search(term, category: category, storefront: player.storefront)
        } catch {
            errorText = error.localizedDescription
            results = []
        }
    }
}
