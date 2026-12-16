import SwiftUI
import AVKit
import MediaPlayer

struct PlayerView: View {
    @EnvironmentObject private var player: LivePlayer
    @Environment(\.dismiss) private var dismiss
    @State private var showQueue = false

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                background
                if proxy.size.width > proxy.size.height {
                    landscapeLayout(size: proxy.size)
                } else {
                    portraitLayout
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .presentationDragIndicator(.hidden)
        .sheet(isPresented: $showQueue) {
            queueSheet
        }
    }

    private var portraitLayout: some View {
            VStack(spacing: 0) {
                Capsule()
                    .fill(.white.opacity(0.45))
                    .frame(width: 38, height: 5)
                    .padding(.top, 10)
                    .padding(.bottom, 26)

                cover
                    .padding(.horizontal, 28)

                titleBlock
                    .padding(.horizontal, 28)
                    .padding(.top, 34)

                progressBlock
                    .padding(.horizontal, 28)
                    .padding(.top, 22)

                controls
                    .padding(.top, 30)

                volumeBlock
                    .padding(.horizontal, 28)
                    .padding(.top, 34)

                bottomRow
                    .padding(.horizontal, 36)
                    .padding(.top, 26)

                Spacer(minLength: 12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Landscape, Apple Music style: square cover on the left, the same
    /// title / progress / controls / volume / bottom buttons stacked on
    /// the right. Same subviews as portrait, so state and actions match.
    private func landscapeLayout(size: CGSize) -> some View {
        let coverSide = min(size.height - 56, size.width * 0.42)
        return ZStack(alignment: .top) {
            HStack(alignment: .center, spacing: 34) {
                cover
                    .frame(width: coverSide, height: coverSide)

                VStack(spacing: 0) {
                    titleBlock

                    progressBlock
                        .padding(.top, 20)

                    controls
                        .padding(.top, 18)

                    volumeBlock
                        .padding(.top, 20)

                    bottomRow
                        .padding(.horizontal, 8)
                        .padding(.top, 14)
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 34)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Capsule()
                .fill(.white.opacity(0.45))
                .frame(width: 38, height: 5)
                .padding(.top, 8)
        }
    }

    private var room: LiveRoom? { player.currentRoom }

    private var background: some View {
        Color.black
            .overlay {
                AsyncImage(url: room?.coverURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    LinearGradient(colors: [.pink.opacity(0.55), .blue.opacity(0.55)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                }
                .blur(radius: 55)
                .scaleEffect(1.25)
            }
            .overlay { Color.black.opacity(0.42) }
            .clipped()
            .ignoresSafeArea()
    }

    private var cover: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay {
                AsyncImage(url: room?.coverURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    ZStack {
                        LinearGradient(colors: [.pink.opacity(0.7), .blue.opacity(0.7)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.system(size: 54, weight: .light))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.45), radius: 26, x: 0, y: 14)
        .overlay {
            if player.isBuffering {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
            }
        }
    }

    private var titleBlock: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(room?.title ?? "直播")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
            }
            Spacer()
            Menu {
                if let url = room?.webURL {
                    ShareLink(item: url) {
                        Label("分享直播间", systemImage: "square.and.arrow.up")
                    }
                    Link(destination: url) {
                        Label("在 Bilibili 打开", systemImage: "safari")
                    }
                    Button {
                        UIPasteboard.general.string = url.absoluteString
                    } label: {
                        Label("复制直播间链接", systemImage: "doc.on.doc")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
            }
            .liveGlass(radius: 999)
        }
    }

    private var subtitle: String {
        guard let room else { return "" }
        var parts = [room.uname]
        if !room.areaName.isEmpty { parts.append(room.areaName) }
        if room.online > 0 { parts.append("\(room.onlineText) 人") }
        
        return parts.joined(separator: " · ")
    }

    private var progressBlock: some View {
        VStack(spacing: 8) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.28))
                    Capsule().fill(.white.opacity(0.92))
                        .frame(width: max(10, proxy.size.width * liveProgress))
                }
            }
            .frame(height: 5)

            HStack {
                Text(elapsedText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.65))
                Spacer()
                if let error = player.errorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red.opacity(0.95))
                        .lineLimit(1)
                    Button("重试") { player.retry() }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                } else {
                    HStack(spacing: 5) {
                        Circle().fill(.red).frame(width: 7, height: 7)
                        Text("LIVE")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
            }
        }
    }

    /// Decorative live-edge progress: fills over each hour of listening.
    private var liveProgress: CGFloat {
        let withinHour = player.elapsedSeconds % 3600
        return CGFloat(withinHour) / 3600.0
    }

    private var elapsedText: String {
        let total = player.elapsedSeconds
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }

    private var controls: some View {
        HStack(spacing: 54) {
            Button { player.previous() } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .opacity(player.queue.count > 1 ? 1 : 0.35)
            .disabled(player.queue.count <= 1)

            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 54, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 72, height: 72)
                    .contentTransition(.symbolEffect(.replace))
            }

            Button { player.next() } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .opacity(player.queue.count > 1 ? 1 : 0.35)
            .disabled(player.queue.count <= 1)
        }
    }

    private var volumeBlock: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.fill")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.65))
            SystemVolumeView()
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .clipped()
            Image(systemName: "speaker.wave.3.fill")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.65))
        }
    }

    private var bottomRow: some View {
        HStack {
            if let url = room?.webURL {
                ShareLink(item: url) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 44, height: 44)
                }
            }
            Spacer()
            RoutePickerView()
                .frame(width: 44, height: 44)
            Spacer()
            Button { showQueue = true } label: {
                Image(systemName: "list.bullet")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 44, height: 44)
            }
        }
    }

    private var queueSheet: some View {
        NavigationStack {
            List {
                ForEach(Array(player.queue.enumerated()), id: \.element.id) { index, room in
                    Button {
                        player.play(room: room, in: player.queue)
                        showQueue = false
                    } label: {
                        HStack(spacing: 12) {
                            AsyncImage(url: room.faceURL) { image in
                                image.resizable().scaledToFill()
                            } placeholder: {
                                Image(systemName: "person.crop.circle.fill")
                                    .resizable()
                                    .foregroundStyle(.secondary)
                            }
                            .frame(width: 42, height: 42)
                            .clipShape(Circle())

                            VStack(alignment: .leading, spacing: 3) {
                                Text(room.uname)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(room.title)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if index == player.currentIndex {
                                Image(systemName: "speaker.wave.2.fill")
                                    .foregroundStyle(.pink)
                            }
                        }
                    }
                }
            }
            .navigationTitle("直播列表")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { showQueue = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct SystemVolumeView: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.showsRouteButton = false
        view.tintColor = .white
        return view
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

struct RoutePickerView: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView(frame: .zero)
        view.tintColor = .white
        view.activeTintColor = .systemPink
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
