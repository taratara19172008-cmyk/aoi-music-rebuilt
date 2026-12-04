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
                    Image(systemName: "arrow.clockwise")
                        .font(.headline)
                        .padding(10)
                        .aoiGlass(radius: 14, interactive: true)
                }
                .buttonStyle(.plain)
                .disabled(loading)
            }

            if loading && stations.isEmpty {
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
                .overlay(alignment: .bottom) {
                    if loading {
                        ProgressView().padding(10).aoiGlass(radius: 14, interactive: false)
                    }
                }
            } else {
                VStack(spacing: 14) {
                    ContentUnavailableView(
                        AoiStrings.value("noStations"),
                        systemImage: "dot.radiowaves.left.and.right",
                        description: Text(errorText ?? AoiStrings.value("noStationsHint"))
                    )
                    Button {
                        Task { await load() }
                    } label: {
                        Label(AoiStrings.value("retry"), systemImage: "arrow.clockwise")
                            .padding(.horizontal, 18)
                            .padding(.vertical, 11)
                            .aoiGlass(radius: 17, interactive: true)
                    }
                    .buttonStyle(.plain)
                    .disabled(loading)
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
            if stations.isEmpty {
                errorText = AoiStrings.value("noStationsHint")
                EngineBridge.shared.appendLog("radio load completed with zero stations")
            }
        } catch {
            stations = []
            EngineBridge.shared.appendLog("radio load failed: \(error.localizedDescription)")
            // Show a human-readable retry message. HTTP status and response
            // details stay in the runtime log; a catalog 401 is not evidence
            // that the listener needs to sign in or that a specific token is bad.
            errorText = AoiStrings.value("radioUnavailable")
        }
    }
}
