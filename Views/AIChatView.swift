import SwiftUI

struct AIChatView: View {
    var seedPrompt: String = ""
    @ObservedObject var ai = AIClient.shared
    @ObservedObject var player = Player.shared
    @Environment(\.dismiss) private var dismiss
    @State private var prompt = ""
    @State private var results: [MusicItem] = []
    @State private var errorText: String?
    @State private var history: [String] = []
    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                if history.isEmpty {
                    ContentUnavailableView(AoiStrings.value("aiConsultant"), systemImage: "sparkles", description: Text(AoiStrings.value("aiDescription")))
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            ForEach(Array(history.enumerated()), id: \.offset) { _, text in
                                Text(text).font(.subheadline).padding(12).frame(maxWidth: .infinity, alignment: .trailing).background(.quaternary, in: RoundedRectangle(cornerRadius: 16))
                            }
                            ForEach(results) { item in SongRecommendationCard(item: item) { player.playSongs([item]) } }
                        }.padding(.horizontal, 14)
                    }
                }
                if let errorText { Text(errorText).font(.caption).foregroundStyle(.red).padding(.horizontal) }
                HStack(spacing: 8) {
                    TextField(AoiStrings.value("whatToHear"), text: $prompt, axis: .vertical).lineLimit(1...4).padding(12).background(.quaternary, in: RoundedRectangle(cornerRadius: 18))
                    Button { Task { await generate() } } label: { Image(systemName: "arrow.up").foregroundStyle(.white).frame(width: 44, height: 44).background(AppSettings.shared.accentTint, in: Circle()) }.disabled(ai.isGenerating || prompt.trimmingCharacters(in: .whitespaces).isEmpty)
                }.padding(.horizontal, 14).padding(.bottom, 8)
            }
            .navigationTitle(AoiStrings.value("aiRecommendations")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(AoiStrings.value("done")) { dismiss() } } }
        }.onAppear { if !seedPrompt.isEmpty { prompt = seedPrompt } }
    }
    @MainActor private func generate() async {
        let value = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        history.append(value); prompt = ""; errorText = nil
        do { results = try await ai.recommendSongs(prompt: value, contextItems: player.recentlyPlayed + player.favorites); if results.isEmpty { errorText = AoiStrings.value("noPlayable") } }
        catch { errorText = error.localizedDescription }
    }
}
