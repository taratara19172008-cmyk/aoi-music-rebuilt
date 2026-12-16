import SwiftUI
import UserNotifications

struct LiveListView: View {
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var player: LivePlayer

    @State private var followingRooms: [LiveRoom] = []
    @State private var recommendedRooms: [LiveRoom] = []
    @State private var searchResults: [LiveRoom] = []
    @State private var searchText = ""
    @State private var isSearchMode = false
    @State private var isLoading = false
    @State private var isSearching = false
    @State private var errorMessage: String?
    @State private var showLogin = false
    @State private var showPlayer = false
    @State private var hasLoaded = false
    @State private var followedUIDs: Set<Int> = []

    var body: some View {
        ZStack(alignment: .bottom) {
            background
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    if isSearchMode {
                        searchSection
                    } else {
                        followingSection
                        recommendedSection
                    }
                    if let errorMessage {
                        errorView(errorMessage)
                    }
                    Color.clear.frame(height: player.currentRoom == nil ? 24 : 92)
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                // Landscape: keep the column (search bar, rows) at a
                // readable width and centred instead of stretching
                // edge to edge. Portrait is narrower than the cap, so
                // it is unaffected.
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .refreshable { await load() }

            if player.currentRoom != nil {
                miniPlayer
                    .frame(maxWidth: 760)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 14)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: player.currentRoom?.roomId)
        .task {
            if !hasLoaded {
                hasLoaded = true
                await load()
            }
        }
        .onChange(of: session.isLoggedIn) { _, _ in
            Task { await load() }
        }
        .sheet(isPresented: $showLogin) {
            LoginView()
                .environmentObject(session)
        }
        .sheet(isPresented: $showPlayer) {
            PlayerView()
                .environmentObject(player)
                .presentationDetents([.large])
        }
    }

    private var background: some View {
        PinkGlassBackground()
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            Button { showLogin = true } label: {
                Group {
                    if let faceURL = session.user?.faceURL {
                        AsyncImage(url: faceURL) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Image(systemName: "person.crop.circle.fill")
                                .resizable()
                                .foregroundStyle(.white)
                        }
                    } else {
                        Image(systemName: session.isLoggedIn ? "person.crop.circle.fill" : "person.crop.circle")
                            .resizable()
                            .foregroundStyle(.white)
                            .padding(6)
                    }
                }
                .frame(width: 42, height: 42)
                .clipShape(Circle())
                .overlay { Circle().stroke(.white.opacity(0.55), lineWidth: 1) }
            }
            .blueGlass(radius: 999)
            .accessibilityLabel(session.isLoggedIn ? "账号" : "登录")

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.white)
                TextField("搜索直播间、UP主", text: $searchText,
                          prompt: Text("搜索直播间、UP主").foregroundStyle(.white.opacity(0.75)))
                    .foregroundStyle(.white)
                    .tint(.white)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { Task { await runSearch() } }
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                        isSearchMode = false
                        searchResults = []
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .blueGlass(radius: 999)
        }
    }

    // MARK: - Sections

    private var followingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("关注的直播")
            if !session.isLoggedIn {
                Button { showLogin = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "person.crop.circle.badge.plus")
                            .font(.title3)
                            .foregroundStyle(.white)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("登录后显示关注的直播")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.white)
                            Text("点左上角圆圈，扫码登录")
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.8))
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    .padding(16)
                }
                .blueGlass(radius: 22)
            } else if followingRooms.isEmpty && !isLoading {
                Text("关注的 UP 现在都没开播")
                    .font(.subheadline)
                    .foregroundStyle(deepRose.opacity(0.85))
                    .padding(.vertical, 6)
            } else {
                roomRows(followingRooms)
            }
        }
    }

    private var recommendedSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                sectionTitle("推荐直播")
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(deepRose)
                }
            }
            if recommendedRooms.isEmpty && !isLoading && errorMessage == nil {
                Text("暂时没有推荐直播，下拉刷新试试")
                    .font(.subheadline)
                    .foregroundStyle(deepRose.opacity(0.85))
                    .padding(.vertical, 6)
            } else {
                roomRows(recommendedRooms)
            }
        }
    }

    private var searchSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                sectionTitle("搜索结果")
                if isSearching {
                    ProgressView()
                        .controlSize(.small)
                        .tint(deepRose)
                }
            }
            if searchResults.isEmpty && !isSearching {
                Text("没搜到这个频道")
                    .font(.subheadline)
                    .foregroundStyle(deepRose.opacity(0.85))
                    .padding(.vertical, 6)
            } else {
                roomRows(searchResults)
            }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.title3.weight(.bold))
            .foregroundStyle(deepRose)
    }

    private func roomRows(_ rooms: [LiveRoom]) -> some View {
        LazyVStack(spacing: 12) {
            ForEach(rooms) { room in
                Button {
                    guard room.isLive else { return }
                    player.play(room: room, in: rooms.filter(\.isLive))
                    showPlayer = true
                } label: {
                    roomRow(room)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if followedUIDs.contains(room.uid) {
                        Button(role: .destructive) {
                            Task { await toggleFollow(room, follow: false) }
                        } label: { Label("取消关注", systemImage: "heart.slash") }
                    } else {
                        Button {
                            Task { await toggleFollow(room, follow: true) }
                        } label: { Label("关注", systemImage: "heart") }
                    }
                }
            }
        }
    }

    private func roomRow(_ room: LiveRoom) -> some View {
        HStack(spacing: 13) {
            AsyncImage(url: room.faceURL) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Image(systemName: "person.crop.circle.fill")
                    .resizable()
                    .foregroundStyle(.white)
            }
            .frame(width: 54, height: 54)
            .clipShape(Circle())
            .overlay { Circle().stroke(.white.opacity(0.5), lineWidth: 1) }

            VStack(alignment: .leading, spacing: 4) {
                Text(room.uname)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(room.title)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 5) {
                if room.isLive {
                    LiveBadge()
                    if room.online > 0 {
                        Text(room.online > 0 ? "\(room.onlineText) 人" : "")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.8))
                    }
                } else {
                    Text("未开播")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                }
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 13)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .blueGlass(radius: 22)
    }

    private func errorView(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(.white)
            Button("重新加载") {
                Task { await load() }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .blueGlass(radius: 22)
    }

    // MARK: - Mini player

    private var miniPlayer: some View {
        Group {
            HStack(spacing: 12) {
                AsyncImage(url: player.currentRoom?.coverURL ?? player.currentRoom?.faceURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .foregroundStyle(.white)
                }
                .frame(width: 46, height: 46)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(player.currentRoom?.title ?? "直播")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(player.currentRoom?.uname ?? "")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(1)
                }
                Spacer()
                if player.isBuffering {
                    ProgressView()
                        .controlSize(.small)
                        .tint(deepRose)
                }
                Button {
                    player.toggle()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 42, height: 42)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .onTapGesture { showPlayer = true }
        .blueGlass(radius: 24)
        .shadow(color: .black.opacity(0.14), radius: 18, x: 0, y: 8)
    }

    // MARK: - Loading

    private func load() async {
        isLoading = true
        errorMessage = nil
        BilibiliAPI.shared.cookie = session.cookie

        if session.isLoggedIn, session.user == nil {
            do {
                session.setUser(try await BilibiliAPI.shared.currentUser())
            } catch BiliError.notLoggedIn {
                session.logout()
            } catch {
                // Keep the cookie; a network hiccup should not log her out.
            }
        }

        async let recommended = fetchRecommended()
        async let following = fetchFollowing()
        let (recommendedResult, followingResult) = await (recommended, following)
        if let recommendedResult { recommendedRooms = recommendedResult }
        if let followingResult {
            followingRooms = followingResult
            followedUIDs.formUnion(followingResult.map(\.uid))
            if let mid = session.user?.mid {
                followedUIDs.formUnion(await BilibiliAPI.shared.followedUIDs(vmid: mid))
            }
            LiveNotifier.shared.noteKnownLive(followingResult)
        }
        isLoading = false
        await refreshOnlineCounts()
    }

    private func refreshOnlineCounts() async {
        for room in recommendedRooms + followingRooms {
            let count = await BilibiliAPI.shared.onlineCount(roomId: room.roomId, uid: room.uid)
            if count > 0 {
                if let i = recommendedRooms.firstIndex(where: { $0.roomId == room.roomId }) { recommendedRooms[i].online = count }
                if let i = followingRooms.firstIndex(where: { $0.roomId == room.roomId }) { followingRooms[i].online = count }
            }
        }
    }

    private func fetchRecommended() async -> [LiveRoom]? {
        for attempt in 0..<4 {
            do {
                return try await BilibiliAPI.shared.recommendedRooms()
            } catch {
                if attempt == 3 {
                    Task { try? await Task.sleep(nanoseconds: 20_000_000_000); await load() }
                    return nil
                }
                try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 1_500_000_000)
            }
        }
        return nil
    }

    private func fetchFollowing() async -> [LiveRoom]? {
        guard session.isLoggedIn else { return [] }
        do {
            return try await BilibiliAPI.shared.followingRooms()
        } catch {
            // Following failing should not blank the whole page.
            return nil
        }
    }

    private func toggleFollow(_ room: LiveRoom, follow: Bool) async {
        guard session.isLoggedIn else { showLogin = true; return }
        BilibiliAPI.shared.cookie = session.cookie
        if await BilibiliAPI.shared.setFollowing(uid: room.uid, follow: follow) {
            if follow { followedUIDs.insert(room.uid) } else { followedUIDs.remove(room.uid) }
            await load()
        }
    }

    private func runSearch() async {
        let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }
        isSearchMode = true
        isSearching = true
        errorMessage = nil
        do {
            searchResults = try await BilibiliAPI.shared.searchRooms(keyword: keyword)
        } catch {
            searchResults = []
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "搜索失败"
        }
        isSearching = false
    }
}
