import SwiftUI

struct RadioView: View {
    @State private var stations: [RadioStation] = []
    @State private var loading = false
    @State private var errorText: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(AoiStrings.value("radioTitle")).font(.largeTitle.bold())
            if loading { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            else if stations.isEmpty {
                ContentUnavailableView(AoiStrings.value("noStations"), systemImage: "dot.radiowaves.left.and.right", description: Text(errorText ?? AoiStrings.value("noStationsHint")))
                Spacer()
            } else {
                ScrollView { LazyVStack(spacing: 10) { ForEach(stations) { station in StationCard(station: station) { Player.shared.playStation(station) } } } }
            }
        }.padding(18).task { await load() }
    }
    @MainActor private func load() async {
        loading = true; defer { loading = false }
        do { stations = try await APIClient.shared.stations(storefront: Player.shared.storefront); errorText = nil }
        catch { stations = []; errorText = error.localizedDescription }
    }
}
