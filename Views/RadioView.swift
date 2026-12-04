import SwiftUI

struct RadioView: View {
    @ObservedObject private var player = Player.shared
    @State private var stations: [RadioStation] = []
    @State private var loading = false
    @State private var errorText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text(AoiStrings.value("radioTitle")).font(.largeTitle.bold())
                Spacer()
                Button { Task { await load() } } label: {
                    Image(systemName: "arrow.clockwise").font(.headline).padding(10).aoiGlass(radius: 14)
                }
                .disabled(loading)
            }

            if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !stations.isEmpty {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 12) {
                        ForEach(stations) { station in
                            StationCard(station: station) { player.playStation(station) }
                        }
                    }
                    .padding(.vertical, 4)
                }
            } else {
                VStack(spacing: 14) {
                    ContentUnavailableView(
                        AoiStrings.value("noStations"),
                        systemImage: "dot.radiowaves.left.and.right",
                        description: Text(errorText ?? AoiStrings.value("noStationsHint"))
                    )
                    if !player.isAuthorized {
                        Button { player.authorize() } label: {
                            Label(AoiStrings.value("connectAccount"), systemImage: "apple.logo")
                                .padding(.horizontal, 18).padding(.vertical, 11)
                                .aoiGlass(radius: 18)
                        }
                        .buttonStyle(.plain)
                    }
                    Button(AoiStrings.value("retry")) { Task { await load() } }
                        .buttonStyle(.bordered)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(18)
        .task { await load() }
    }

    @MainActor
    private func load() async {
        guard !loading else { return }
        loading = true
        errorText = nil
        defer { loading = false }
        do {
            stations = try await APIClient.shared.stations(storefront: player.storefront)
            if stations.isEmpty { errorText = AoiStrings.value("noStationsHint") }
        } catch {
            stations = []
            EngineBridge.shared.appendLog("radio catalog load failed: \(error.localizedDescription)")
            if let apiError = error as? APIError {
                switch apiError {
                case .missingDeveloperToken:
                    errorText = AoiStrings.value("radioConfigError")
                case .http(let status, _) where status == 401:
                    // Catalog 401 is a Developer Token Authorization-header failure,
                    // not proof that the listener lacks a Music-User-Token.
                    errorText = AoiStrings.value("radioConfigError")
                default:
                    errorText = AoiStrings.value("radioUnavailable")
                }
            } else {
                errorText = AoiStrings.value("radioUnavailable")
            }
        }
    }
}
