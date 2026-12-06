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
    @Published private(set) var seekCompletionToken = 0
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
    @Published private(set) var recommendationGroups: [MusicRecommendationGroup] = []
    @Published private(set) var heavyRotation: [MusicItem] = []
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
    private var remoteCommandReassertCount = 0
    private var lastRemoteCommandReassertLogAt: TimeInterval = 0
    private var lastLoggedNowPlayingState: Bool?
    private var lastPlaybackSequence = 0
    private var lastPlaybackSession: String?
    private var lastAppliedPlaybackDiagnostic = ""
    private var lastWidgetArtworkURL: URL?
    private var seekRequestSequence: UInt64 = 0
    private var lockScreenArtworkURL: URL?
    private var widgetArtworkTask: Task<Void, Never>?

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
        let payload = message.payload
        func string(_ key: String, _ fallback: String = "") -> String { payload[key]?.stringValue ?? fallback }
        func number(_ key: String) -> Double { payload[key]?.doubleValue ?? Double(payload[key]?.intValue ?? 0) }
        func bool(_ key: String) -> Bool { payload[key]?.boolValue ?? false }
        switch message.type {
        case "auth":
            isAuthorized = bool("isAuthorized")
            storefront = string("storefront", "cn")
            if isAuthorized { Task { await refreshLibrary() } }
        case "state":
            guard acceptPlaybackSequence(payload) else { break }
            applyEnginePlaying(payload, messageType: message.type)
            if let mode = payload["repeatMode"]?.intValue { repeatMode = min(max(mode, 0), 2) }
            if let value = payload["shuffleMode"]?.boolValue { isShuffled = value }
            if let value = payload["queuePosition"]?.intValue { queuePosition = min(max(value, 0), max(queue.count - 1, 0)) }
            if let encoded = payload["queueIDs"]?.value as? [AnyCodable] {
                let ids = encoded.compactMap(\.stringValue)
                let lookup = Dictionary(queue.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                let reordered = ids.compactMap { lookup[$0] }
                if !reordered.isEmpty { queue = reordered }
            }
            publishNowPlaying()
        case "progress":
            guard acceptPlaybackSequence(payload) else { break }
            progress = max(0, number("currentTime"))
            if number("duration") > 0 { duration = number("duration") }
            applyEnginePlaying(payload, messageType: message.type)
            if bool("seekAcknowledged") { seekCompletionToken &+= 1 }
            checkPreviewClip(catalogDuration: number("catalogDuration"), assetDuration: number("assetDuration"))
            // The progress snapshot carries the engine's authoritative playing
            // state as well as time. It also advances Lock Screen elapsed time.
            publishNowPlaying()
        case "seekFailed":
            bridge.appendLog("seek rejected by engine id=\(string("requestId", "unknown")): \(string("message", "unknown error"))")
            seekCompletionToken &+= 1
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

    private func applyEnginePlaying(_ payload: [String: AnyCodable], messageType: String) {
        let incoming: Bool
        if let engineValue = payload["isPlaying"]?.boolValue {
            incoming = engineValue
        } else if let instanceValue = payload["instanceIsPlaying"]?.boolValue {
            incoming = instanceValue
            bridge.appendLog("Player isPlaying fallback source=instanceIsPlaying type=\(messageType) value=\(incoming)")
        } else if let rawPlaybackState = payload["playbackState"]?.stringValue {
            incoming = rawPlaybackState.lowercased() == "playing"
            bridge.appendLog("Player isPlaying fallback source=playbackState type=\(messageType) raw=\(rawPlaybackState) value=\(incoming)")
        } else if let rawPlaybackState = payload["playbackState"]?.intValue {
            incoming = rawPlaybackState == 2
            bridge.appendLog("Player isPlaying fallback source=playbackState type=\(messageType) raw=\(rawPlaybackState) value=\(incoming)")
        } else {
            let rawType = payload["isPlaying"].map { String(reflecting: type(of: $0.value)) } ?? "missing"
            bridge.appendLog("Player invalid isPlaying payload; retaining previous value type=\(messageType) rawType=\(rawType) stateSource=\(payload["stateSource"]?.stringValue ?? "missing")")
            return
        }
        let source = payload["stateSource"]?.stringValue ?? "unknown"
        let instanceType = payload["instanceIsPlayingType"]?.stringValue ?? "unknown"
        let sequence = payload["sequence"]?.intValue ?? 0
        let session = payload["playbackSession"]?.stringValue ?? "missing"
        let previous = isPlaying
        isPlaying = incoming
        let signature = "\(messageType)|\(source)|\(instanceType)|\(incoming)|\(session)|\(sequence)"
        if previous != incoming || lastAppliedPlaybackDiagnostic.isEmpty ||
            lastAppliedPlaybackDiagnostic.components(separatedBy: "|").prefix(3).joined(separator: "|") != "\(messageType)|\(source)|\(instanceType)" {
            bridge.appendLog("Player.isPlaying assigned type=\(messageType) value=\(incoming) previous=\(previous) source=\(source) instanceType=\(instanceType) session=\(session) sequence=\(sequence)")
        }
        lastAppliedPlaybackDiagnostic = signature
    }

    func appendPlaybackDiagnostics(reason: String) {
        bridge.appendLog("health Player.shared reason=\(reason) isPlaying=\(isPlaying) progress=\(progress) duration=\(duration) session=\(lastPlaybackSession ?? "none") sequence=\(lastPlaybackSequence) lastApply=\(lastAppliedPlaybackDiagnostic)")
        let center = MPRemoteCommandCenter.shared()
        let commands: [(String, MPRemoteCommand)] = [
            ("skipForward", center.skipForwardCommand),
            ("skipBackward", center.skipBackwardCommand),
            ("seekForward", center.seekForwardCommand),
            ("seekBackward", center.seekBackwardCommand),
            ("changePlaybackPosition", center.changePlaybackPositionCommand),
            ("play", center.playCommand),
            ("pause", center.pauseCommand),
            ("nextTrack", center.nextTrackCommand),
            ("previousTrack", center.previousTrackCommand)
        ]
        let summary = commands.map { "\($0.0)=\($0.1.isEnabled)" }.joined(separator: " ")
        bridge.appendLog("health Native MPRemoteCommandCenter reason=\(reason) \(summary)")
    }

    private func acceptPlaybackSequence(_ payload: [String: AnyCodable]) -> Bool {
        if let session = payload["playbackSession"]?.stringValue, !session.isEmpty {
            if lastPlaybackSession != session {
                bridge.appendLog("playback snapshot session changed; sequence reset")
                lastPlaybackSession = session
                lastPlaybackSequence = 0
            }
        }
        guard let sequence = payload["sequence"]?.intValue, sequence > 0 else { return true }
        guard sequence > lastPlaybackSequence else {
            bridge.appendLog("stale playback snapshot dropped sequence=\(sequence) last=\(lastPlaybackSequence)")
            return false
        }
        lastPlaybackSequence = sequence
        return true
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

    func togglePlayback() { bridge.call("togglePlayback") }
    func play() { bridge.play() }
    func pause() { bridge.pause() }
    func next() { bridge.next() }
    func previous() { bridge.prev() }
    func seek(to seconds: Double, requestID: String? = nil) {
        seekRequestSequence &+= 1
        let identifier = requestID ?? "player-seek-\(seekRequestSequence)"
        let target = max(0, seconds)
        bridge.appendLog("Player seek dispatch #\(seekRequestSequence) id=\(identifier) target=\(String(format: "%.2f", target))s")
        bridge.seek(target, requestID: identifier)
    }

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
                try await self.api.setRating(itemID: itemID, type: item.type, liked: shouldLike)
                if shouldLike && self.tombstones.contains(itemID) {
                    self.favorites.removeAll { $0.id == itemID }
                    self.persistFavorites()
                }
            } catch {
                self.bridge.appendLog("rating update failed: \(error.localizedDescription)")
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

        // Each request is isolated. A failing ratings endpoint must not prevent
        // playlists, songs, artists, history or recommendations from updating.
        do {
            libraryPlaylists = try await api.libraryItems(kind: "playlists")
        } catch {
            bridge.appendLog("library playlists refresh failed: \(error.localizedDescription)")
        }

        do {
            librarySongs = try await api.libraryItems(kind: "songs")
        } catch {
            bridge.appendLog("library songs refresh failed: \(error.localizedDescription)")
        }

        do {
            libraryArtists = try await api.libraryItems(kind: "artists")
        } catch {
            bridge.appendLog("library artists refresh failed: \(error.localizedDescription)")
        }

        var libraryAlbums: [MusicItem] = []
        do {
            libraryAlbums = try await api.libraryItems(kind: "albums")
        } catch {
            bridge.appendLog("library albums refresh for ratings failed: \(error.localizedDescription)")
        }

        // Ratings use typed endpoints with explicit library IDs. This call
        // independently tolerates a failed songs or albums ratings batch.
        let remoteFavorites = await api.ratedItems(
            librarySongs: librarySongs,
            libraryAlbums: libraryAlbums,
            libraryPlaylists: libraryPlaylists
        )
        var merged = favorites.filter { !tombstones.contains($0.id) }
        for item in remoteFavorites where !tombstones.contains(item.id) && !merged.contains(where: { $0.id == item.id }) {
            merged.append(item)
        }
        favorites = merged
        persistFavorites()

        do {
            recentlyPlayed = try await api.recentlyPlayed()
        } catch {
            bridge.appendLog("recently played refresh failed: \(error.localizedDescription)")
        }

        do {
            recommendationGroups = try await api.recommendationGroups()
            recommendations = recommendationGroups.flatMap(\.items)
        } catch {
            bridge.appendLog("recommendations refresh failed: \(error.localizedDescription)")
        }

        do {
            heavyRotation = try await api.heavyRotation()
        } catch {
            bridge.appendLog("heavy rotation refresh failed: \(error.localizedDescription)")
        }
    }

    private func persistFavorites() {
        if let data = try? JSONEncoder().encode(favorites) { UserDefaults.standard.set(data, forKey: favoritesKey) }
    }

    func addSong(_ song: MusicItem, to playlistID: String) async throws { try await api.addSongs([song.id], to: playlistID); await refreshLibrary() }
    func deleteSong(_ song: MusicItem, from playlistID: String) async throws { try await api.removeSong(song.id, from: playlistID); await refreshLibrary() }

    private func publishNowPlaying() {
        guard let item = currentItem else {
            widgetArtworkTask?.cancel()
            lastWidgetArtworkURL = nil
            WidgetSharedStore.write(.empty)
            let center = MPNowPlayingInfoCenter.default()
            center.nowPlayingInfo = nil
            setNativeNowPlayingPlaybackState(center, reason: "publishNowPlaying.empty")
            reassertRemoteCommandAvailability(reason: "publishNowPlaying.empty")
            return
        }

        let artworkURL = item.artworkURL
        let previousSnapshot = WidgetSharedStore.read()
        let retainedArtwork = previousSnapshot.artworkURL == artworkURL?.absoluteString
            ? previousSnapshot.artworkData
            : nil
        WidgetSharedStore.write(
            WidgetPlaybackSnapshot(
                title: item.title,
                artist: item.artistName,
                artworkURL: artworkURL?.absoluteString,
                artworkData: retainedArtwork,
                isPlaying: isPlaying,
                updatedAt: Date()
            )
        )

        // The SDK headers expose playbackState with iOS 13+ availability.
        // Apple's current documentation still says its behavior only applies
        // to macOS, so keep PlaybackRate as the cross-platform Now Playing
        // signal and also reassert playbackState as an additional declaration.
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.title,
            MPMediaItemPropertyArtist: item.artistName,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: progress
        ]
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if !queue.isEmpty {
            info[MPNowPlayingInfoPropertyPlaybackQueueCount] = queue.count
            info[MPNowPlayingInfoPropertyPlaybackQueueIndex] = min(max(queuePosition, 0), queue.count - 1)
        }

        // Progress updates rebuild the now-playing dictionary. Preserve the
        // already downloaded artwork for the same URL instead of dropping it
        // on every 500ms progress event.
        if artworkURL != nil, artworkURL == lockScreenArtworkURL,
           let currentArtwork = MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork] {
            info[MPMediaItemPropertyArtwork] = currentArtwork
        } else if artworkURL != lockScreenArtworkURL {
            lockScreenArtworkURL = nil
        }
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = info
        setNativeNowPlayingPlaybackState(center, reason: "publishNowPlaying")
        // Reassert after writing Now Playing metadata, because this is the
        // point at which native Lock Screen controls may be recalculated.
        reassertRemoteCommandAvailability(reason: "publishNowPlaying")

        guard let artworkURL else {
            widgetArtworkTask?.cancel()
            lastWidgetArtworkURL = nil
            lockScreenArtworkURL = nil
            return
        }
        guard artworkURL != lastWidgetArtworkURL else { return }

        lastWidgetArtworkURL = artworkURL
        widgetArtworkTask?.cancel()
        widgetArtworkTask = Task { [weak self] in
            guard let self else { return }
            guard let (data, _) = try? await URLSession.shared.data(from: artworkURL),
                  !Task.isCancelled,
                  let image = UIImage(data: data),
                  self.currentItem?.artworkURL == artworkURL else {
                if self.currentItem?.artworkURL == artworkURL {
                    self.lastWidgetArtworkURL = nil
                }
                return
            }

            let widgetData = Self.widgetArtworkData(from: image)
            if let widgetData {
                WidgetSharedStore.updateArtwork(widgetData, for: artworkURL.absoluteString)
            }

            let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            self.lockScreenArtworkURL = artworkURL
            var latest = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
            latest[MPMediaItemPropertyArtwork] = artwork
            MPNowPlayingInfoCenter.default().nowPlayingInfo = latest
            self.reassertRemoteCommandAvailability(reason: "artworkUpdate")
        }
    }

    private func setNativeNowPlayingPlaybackState(_ center: MPNowPlayingInfoCenter, reason: String) {
        if #available(iOS 13.0, *) {
            center.playbackState = isPlaying ? .playing : .paused
        }
        guard lastLoggedNowPlayingState != isPlaying else { return }
        let stateName = isPlaying ? "playing" : "paused"
        let rate = isPlaying ? 1.0 : 0.0
        bridge.appendLog("MPNowPlayingInfoCenter playbackState=\(stateName) playbackRate=\(rate) reason=\(reason)")
        lastLoggedNowPlayingState = isPlaying
    }

    private static func widgetArtworkData(from image: UIImage) -> Data? {
        let sourceSize = image.size
        guard sourceSize.width > 0, sourceSize.height > 0 else { return nil }
        let scale = min(1, 512 / max(sourceSize.width, sourceSize.height))
        let target = CGSize(width: max(1, sourceSize.width * scale), height: max(1, sourceSize.height * scale))
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { context in
            UIColor.black.setFill()
            context.cgContext.fill(CGRect(origin: .zero, size: target))
            image.draw(in: CGRect(origin: .zero, size: target))
        }.jpegData(compressionQuality: 0.84)
    }

    private func reassertRemoteCommandAvailability(reason: String) {
        let center = MPRemoteCommandCenter.shared()
        let commands: [(String, MPRemoteCommand, Bool)] = [
            ("skipForward", center.skipForwardCommand, false),
            ("skipBackward", center.skipBackwardCommand, false),
            ("seekForward", center.seekForwardCommand, false),
            ("seekBackward", center.seekBackwardCommand, false),
            ("changePlaybackPosition", center.changePlaybackPositionCommand, false),
            ("changePlaybackRate", center.changePlaybackRateCommand, false),
            ("stop", center.stopCommand, false),
            ("rating", center.ratingCommand, false),
            ("like", center.likeCommand, false),
            ("dislike", center.dislikeCommand, false),
            ("bookmark", center.bookmarkCommand, false),
            ("enableLanguageOption", center.enableLanguageOptionCommand, false),
            ("disableLanguageOption", center.disableLanguageOptionCommand, false),
            ("play", center.playCommand, true),
            ("pause", center.pauseCommand, true),
            ("togglePlayPause", center.togglePlayPauseCommand, true),
            ("nextTrack", center.nextTrackCommand, true),
            ("previousTrack", center.previousTrackCommand, true)
        ]

        var corrected: [String] = []
        for (name, command, expectedEnabled) in commands {
            if command.isEnabled != expectedEnabled { corrected.append(name) }
            command.isEnabled = expectedEnabled
        }

        remoteCommandReassertCount += 1
        let now = ProcessInfo.processInfo.systemUptime
        // publishNowPlaying() runs on the 500ms progress cadence. Reassert on
        // every publish, but keep logs useful: log every correction and emit a
        // periodic heartbeat with the reassertion count when state is stable.
        let isRoutinePublish = reason.hasPrefix("publishNowPlaying")
        if !isRoutinePublish || !corrected.isEmpty || now - lastRemoteCommandReassertLogAt >= 10 {
            let correctedText = corrected.isEmpty ? "none" : corrected.joined(separator: ",")
            for (name, command, expectedEnabled) in commands {
                bridge.appendLog("MPRemoteCommandCenter action=\(name) isEnabled=\(command.isEnabled) expected=\(expectedEnabled) reason=\(reason)")
            }
            bridge.appendLog("MPRemoteCommandCenter reasserted reason=\(reason) count=\(remoteCommandReassertCount) corrected=\(correctedText) skip/seek=disabled play/pause=enabled next/previous=enabled")
            lastRemoteCommandReassertLogAt = now
        }
    }

    private func configureRemoteCommands() {
        guard !remoteCommandsInstalled else {
            reassertRemoteCommandAvailability(reason: "configureRemoteCommands.reuse")
            return
        }
        remoteCommandsInstalled = true
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.addTarget { [weak self] _ in Task { @MainActor in self?.play() }; return .success }
        center.pauseCommand.addTarget { [weak self] _ in Task { @MainActor in self?.pause() }; return .success }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in Task { @MainActor in self?.togglePlayback() }; return .success }
        center.nextTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.next() }; return .success }
        center.previousTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.previous() }; return .success }
        reassertRemoteCommandAvailability(reason: "configureRemoteCommands.initial")
    }

    private func installWidgetCommandListener() {
        let observer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), observer, aoiWidgetCommandCallback, WidgetSharedStore.notificationName, nil, .deliverImmediately)
    }

    func consumePendingWidgetCommand() {
        guard let command = WidgetSharedStore.takeCommand() else { return }
        switch command {
        case .toggle: togglePlayback()
        case .next: next()
        case .previous: previous()
        }
    }
}
