import SwiftUI

struct AIChatView: View {
    var seedPrompt: String = ""
    @ObservedObject var ai = AIClient.shared
    @ObservedObject var player = Player.shared
    @Environment(\.dismiss) private var dismiss
    @State private var prompt = ""
    @State private var results: [MusicItem] = []
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                if results.isEmpty && errorText == nil {
                    ContentUnavailableView(AoiStrings.value("aiConsultant"), systemImage: "sparkles", description: Text(AoiStrings.value("aiDescription")))
                } else {
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 12) {
                            ForEach(results) { item in
                                SongRecommendationCard(item: item) { player.playSongs([item]) }
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                    }
                }

                if let errorText {
                    Text(errorText).font(.caption).foregroundStyle(.red).padding(.horizontal)
                }

                HStack(spacing: 8) {
                    TextField(AoiStrings.value("whatToHear"), text: $prompt, axis: .vertical)
                        .lineLimit(1...4)
                        .padding(12)
                        .aoiGlass(radius: 18)
                    Button { Task { await generate() } } label: {
                        Image(systemName: ai.isGenerating ? "hourglass" : "arrow.up")
                            .foregroundStyle(.white)
                            .frame(width: 46, height: 46)
                            .background(AppSettings.shared.accentTint, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(ai.isGenerating || prompt.trimmingCharacters(in: .whitespaces).isEmpty)
                    .aoiGlass(radius: 24)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
            }
            .navigationTitle(AoiStrings.value("aiRecommendations"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(AoiStrings.value("done")) { dismiss() } } }
        }
        .onAppear { if !seedPrompt.isEmpty { prompt = seedPrompt } }
        .presentationBackground(.ultraThinMaterial)
    }

    @MainActor
    private func generate() async {
        let value = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        prompt = ""
        errorText = nil
        do {
            let newResults = try await ai.recommendSongs(prompt: value, contextItems: player.recentlyPlayed + player.favorites)
            if newResults.isEmpty {
                results = []
                errorText = AoiStrings.value("noPlayable")
            } else {
                var seen = Set(results.map(\.id))
                results.append(contentsOf: newResults.filter { seen.insert($0.id).inserted })
            }
        } catch { errorText = error.localizedDescription }
    }
}
