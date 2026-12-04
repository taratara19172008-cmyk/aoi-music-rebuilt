import Foundation
import SwiftUI
import Combine
import MediaPlayer
import CoreFoundation
import UIKit

private func aoiWidgetCommandCallback(_ center: CFNotificationCenter?, _ observer: UnsafeMutableRawPointer?, _ name: CFNotificationName?, _ object: UnsafeRawPointer?, _ userInfo: CFDictionary?) {
    guard let observer else { return }
    let player = Unmanaged<Player>.fromOpaque(observer).takeUnretainedValue()
    Task { @MainActor in player.consumePendingWidgetCommand() }
}

@MainActor
final class Player: ObservableObject {
    static let shared = Player()
    let bridge = EngineBridge.shared
    let api = APIClient.shared

    @Published private(set) var currentItem: MusicItem?
    @Published private(set) var queue: [MusicItem] = []
    @Published private(set) var queuePosition = 0
    @Published private(set) var progress: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var isPlaying = false
    // App convention: 0=off, 1=all, 2=one. Engine reports this convention.
    @Published private(set) var repeatMode = 0
    @Published private(set) var isShuffled = false
    @Published private(set) var isAuthorized = false
    @Published private(set) var storefront = "cn"
    @Published private(set) var favorites: [MusicItem] = []
    @Published private(set) var libraryPlaylists: [MusicItem] = []
    @Published private(set) var librarySongs: [MusicItem] = []
    @Published private(set) var libraryArtists: [MusicItem] = []
    @Published private(set) var recentlyPlayed: [MusicItem] = []
    @Published private(set) var recommendations: [MusicItem] = []
    @Published private(set) var searchHistory: [SearchHistoryEntry] = []
    @Published var selectedItemForDetail: MusicItem?
    @Published var showNowPlaying = false
    @Published var showAIChat = false

    private var cancellables = Set<AnyCancellable>()
    private var tombstones = Set<String>()
    private var ratingTasks: [String: Task<Void, Never>] = [:]
    private var ratingTaskTokens: [String: UUID] = [:]
    private let historyKey = "aoi.search.entities"
    private let favoritesKey = "aoi.favorite.entities"
    private let tombstoneKey = "aoi.favorite.tombstones"
    private var remoteCommandsInstalled = false

    private init() {
        if let data = UserDefaults.standard.data(forKey: historyKey), let values = try? JSONDecoder().decode([SearchHistoryEntry].self, from: data) { searchHistory = values }
        if let data = UserDefaults.standard.data(forKey: favoritesKey), let values = try? JSONDecoder().decode([MusicItem].self, from: data) { favorites = values }
        tombstones = Set(UserDefaults.standard.stringArray(forKey: tombstoneKey) ?? [])
        bridge.$latestMessage.compactMap { $0 }.sink { [weak self] in self?.consume($0) }.store(in: &cancellables)
        bridge.$isAuthorized.assign(to: &$isAuthorized)
        bridge.$storefront.assign(to: &$storefront)
        installWidgetCommandListener()
        configureRemoteCommands()
        Task { await refreshLibrary() }
    }

    private func consume(_ message: EngineMessage) {
        let p = message.payload
        func string(_ key: String, _ fallback: String = "") -> String { p[key]?.stringValue ?? fallback }
        func number(_ key: String) -> Double { p[key]?.doubleValue ?? Double(p[key]?.intValue ?? 0) }
        func bool(_ key: String) -> Bool { p[key]?.boolValue ?? false }
        switch message.type {
        case "auth":
            isAuthorized = bool("isAuthorized")
            storefront = string("storefront", "cn")
            if isAuthorized { Task { await refreshLibrary() } }
        case "state":
            isPlaying = bool("isPlaying") || string("playbackState").lowercased() == "playing"
            if let mode = p["repeatMode"]?.intValue { repeatMode = min(max(mode, 0), 2) }
            if let value = p["shuffleMode"]?.boolValue { isShuffled = value }
            if let value = p["queuePosition"]?.intValue { queuePosition = min(max(value, 0), max(queue.count - 1, 0)) }
            if let encoded = p["queueIDs"]?.value as? [AnyCodable] {
                let ids = encoded.compactMap(\.stringValue)
                let lookup = Dictionary(queue.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                let reordered = ids.compactMap { lookup[$0] }
                if !reordered.isEmpty { queue = reordered }
            }
            publishNowPlaying()
        case "progress":
            progress = max(0, number("currentTime"))
            duration = max(duration, number("duration"))
            checkPreviewClip(catalogDuration: number("catalogDuration"), assetDuration: number("assetDuration"))
        case "item":
            let id = string("id", currentItem?.id ?? UUID().uuidString)
            let next = MusicItem(id: id, type: "songs", title: string("title", currentItem?.title ?? "未知歌曲"), artistName: string("artistName"), albumName: string("albumName"), artworkURL: URL(string: string("artworkURL")), durationMillis: Int(number("durationMillis")))
            currentItem = next
            duration = next.durationSeconds
            progress = 0
            publishNowPlaying()
        case "ready": Task { bridge.authState() }
        case "previewExhausted": handlePreviewExhausted(message)
        default: break
        }
    }

    // Observation only. Engine owns every decision about preview recovery.
    private func checkPreviewClip(catalogDuration: Double, assetDuration: Double) {
        guard catalogDuration > 90, assetDuration >= 10, assetDuration <= 45, assetDuration < catalogDuration * 0.6 else { return }
        bridge.appendLog("Player observed preview-like asset catalog=\(catalogDuration)s asset=\(assetDuration)s; no recovery action")
    }
    private func handlePreviewExhausted(_ message: EngineMessage) {
        bridge.appendLog("legacy previewExhausted observed; no retry, region swap or replay")
    }

    func authorize() { bridge.authorize() }
    func unauthorize() { bridge.unauthorize(); isAuthorized = false }

    func playSongs(_ items: [MusicItem], startIndex: Int = 0, shuffle: Bool? = nil) {
        guard !items.isEmpty else { return }
        queue = items
        queuePosition = min(max(startIndex, 0), items.count - 1)
        currentItem = items[queuePosition]
        isShuffled = shuffle ?? isShuffled
        bridge.playQueue(ids: items.map(\.id), startIndex: queuePosition, shuffle: isShuffled, targetID: currentItem?.id)
        showNowPlaying = true
        publishNowPlaying()
    }
    func playStation(_ station: RadioStation) {
        queue = []
        queuePosition = 0
        currentItem = MusicItem(id: station.id, type: "stations", title: station.name, artworkURL: station.artworkURL)
        bridge.playStation(station.id)
        showNowPlaying = true
        publishNowPlaying()
    }
    func togglePlayback() { isPlaying ? pause() : play() }
    func play() { bridge.play(); isPlaying = true; publishNowPlaying() }
    func pause() { bridge.pause(); isPlaying = false; publishNowPlaying() }
    func next() { bridge.next() }
    func previous() { bridge.prev() }
    func seek(to seconds: Double) { bridge.seek(max(0, seconds)) }
    func jumpToQueue(index: Int) {
        guard queue.indices.contains(index) else { return }
        bridge.jumpTo(index)
        queuePosition = index
        currentItem = queue[index]
        progress = 0
        showNowPlaying = true
        publishNowPlaying()
    }
    func setRepeatMode(_ mode: Int) { repeatMode = min(max(mode, 0), 2); bridge.setRepeat(repeatMode) }
    func setShuffle(_ value: Bool) { isShuffled = value; bridge.setShuffle(value) }

    func addSearchHistory(_ item: MusicItem) {
        searchHistory.removeAll { $0.item.id == item.id }
        searchHistory.insert(SearchHistoryEntry(item: item, usedAt: Date()), at: 0)
        searchHistory = Array(searchHistory.prefix(20))
        if let data = try? JSONEncoder().encode(searchHistory) { UserDefaults.standard.set(data, forKey: historyKey) }
    }

    func toggleFavorite(_ item: MusicItem) {
        let wasFavorite = favorites.contains { $0.id == item.id }
        if wasFavorite { favorites.removeAll { $0.id == item.id }; tombstones.insert(item.id) }
        else { tombstones.remove(item.id); favorites.insert(item, at: 0) }
        UserDefaults.standard.set(Array(tombstones), forKey: tombstoneKey)
        persistFavorites()
        let itemID = item.id
        let shouldLike = !wasFavorite
        let previousTask = ratingTasks[itemID]
        let taskToken = UUID()
        ratingTaskTokens[itemID] = taskToken
        let task = Task { [weak self] in
            await previousTask?.value
            guard let self else { return }
            do {
                try await self.api.setRating(
                    itemID: itemID,
                    type: item.type,
                    liked: shouldLike
                )
                if shouldLike && self.tombstones.contains(itemID) {
                    self.favorites.removeAll { $0.id == itemID }
                    self.persistFavorites()
                }
            } catch {
                self.bridge.appendLog(
                    "rating update failed: \(error.localizedDescription)"
                )
            }
            if self.ratingTaskTokens[itemID] == taskToken {
                self.ratingTasks[itemID] = nil
                self.ratingTaskTokens[itemID] = nil
            }
        }
        ratingTasks[itemID] = task
    }
    func isFavorite(_ item: MusicItem) -> Bool { favorites.contains { $0.id == item.id } && !tombstones.contains(item.id) }

    func refreshLibrary() async {
        guard bridge.isAuthorized else { return }
        do {
            async let playlists = api.libraryItems(kind: "playlists")
            async let songs = api.libraryItems(kind: "songs")
            async let artists = api.libraryItems(kind: "artists")
            async let ratings = api.ratedItems()
            libraryPlaylists = try await playlists
            librarySongs = try await songs
            libraryArtists = try await artists
            let remote = try await ratings
            var merged = favorites
            for item in remote where !tombstones.contains(item.id) && !merged.contains(where: { $0.id == item.id }) { merged.append(item) }
            favorites = merged.filter { !tombstones.contains($0.id) }
            persistFavorites()
            recentlyPlayed = (try? await api.recentlyPlayed()) ?? recentlyPlayed
            recommendations = (try? await api.recommendations()) ?? recommendations
        } catch { bridge.appendLog("library refresh failed: \(error.localizedDescription)") }
    }
    private func persistFavorites() { if let data = try? JSONEncoder().encode(favorites) { UserDefaults.standard.set(data, forKey: favoritesKey) } }
    func addSong(_ song: MusicItem, to playlistID: String) async throws { try await api.addSongs([song.id], to: playlistID); await refreshLibrary() }
    func deleteSong(_ song: MusicItem, from playlistID: String) async throws { try await api.removeSong(song.id, from: playlistID); await refreshLibrary() }

    private func publishNowPlaying() {
        guard let item = currentItem else { WidgetSharedStore.write(.empty); return }
        WidgetSharedStore.write(WidgetPlaybackSnapshot(title: item.title, artist: item.artistName, artworkURL: item.artworkURL?.absoluteString, isPlaying: isPlaying, updatedAt: Date()))
        var info: [String: Any] = [MPMediaItemPropertyTitle: item.title, MPMediaItemPropertyArtist: item.artistName, MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0, MPNowPlayingInfoPropertyElapsedPlaybackTime: progress]
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        if let url = item.artworkURL {
            Task {
                guard let (data, _) = try? await URLSession.shared.data(from: url), let image = UIImage(data: data) else { return }
                let art = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                var latest = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
                latest[MPMediaItemPropertyArtwork] = art
                MPNowPlayingInfoCenter.default().nowPlayingInfo = latest
            }
        }
    }
    private func configureRemoteCommands() {
        guard !remoteCommandsInstalled else { return }
        remoteCommandsInstalled = true
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in Task { @MainActor in self?.play() }; return .success }
        center.pauseCommand.addTarget { [weak self] _ in Task { @MainActor in self?.pause() }; return .success }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in Task { @MainActor in self?.togglePlayback() }; return .success }
        center.nextTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.next() }; return .success }
        center.previousTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.previous() }; return .success }
    }
    private func installWidgetCommandListener() {
        let observer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), observer, aoiWidgetCommandCallback, CFNotificationName(WidgetSharedStore.notificationName), nil, .deliverImmediately)
    }
    func consumePendingWidgetCommand() {
        guard let command = WidgetSharedStore.takeCommand() else { return }
        switch command { case .toggle: togglePlayback(); case .next: next(); case .previous: previous() }
    }
}
