import Foundation
import AVFoundation
import QuartzCore
import MediaPlayer
import CoreImage
import UIKit

@MainActor
final class LivePlayer: NSObject, ObservableObject {
    @Published private(set) var currentRoom: LiveRoom?
    @Published private(set) var queue: [LiveRoom] = []
    @Published private(set) var currentIndex: Int = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var elapsedSeconds = 0

    private var player: AVPlayer?
    private var candidates: [BilibiliAPI.PlayCandidate] = []
    private var candidateIndex = 0
    private var retriedFreshURLs = false
    private var loadTask: Task<Void, Never>?
    private var statusObservation: NSKeyValueObservation?
    private var videoOutput: AVPlayerItemVideoOutput?
    private let ciContext = CIContext()
    private var rateObservation: NSKeyValueObservation?
    private var elapsedTimer: Timer?

    private let streamHeaders = [
        "Referer": "https://www.bilibili.com/",
        "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Safari/605.1.15"
    ]

    override init() {
        super.init()
        configureAudioSession()
        configureRemoteCommands()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleInterruption(_:)),
            name: AVAudioSession.interruptionNotification,
            object: nil
        )
        elapsedTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying else { return }
                self.elapsedSeconds += 1
                // Watch heartbeat every 60s so listening time counts
                // toward Bilibili watch duration / history.
                if self.elapsedSeconds % 60 == 0, let room = self.currentRoom {
                    Task { await BilibiliAPI.shared.reportRoomEntry(roomId: room.roomId) }
                }
            }
        }
    }

    // MARK: - Public control

    func play(room: LiveRoom, in list: [LiveRoom]) {
        queue = list.isEmpty ? [room] : list
        currentIndex = queue.firstIndex(of: room) ?? 0
        load(room: room)
    }

    func toggle() {
        guard currentRoom != nil else { return }
        if isPlaying {
            player?.pause()
            isPlaying = false
            LiveActivityManager.shared.setPlaying(false)
            updateNowPlaying()
        } else if player != nil {
            resumeAtLiveEdge()
        } else if let room = currentRoom {
            load(room: room)
        }
    }

    func next() {
        guard queue.count > 1 else { return }
        currentIndex = (currentIndex + 1) % queue.count
        load(room: queue[currentIndex])
    }

    func previous() {
        guard queue.count > 1 else { return }
        currentIndex = (currentIndex - 1 + queue.count) % queue.count
        load(room: queue[currentIndex])
    }

    func retry() {
        guard let room = currentRoom else { return }
        load(room: room)
    }

    // MARK: - Loading

    private func load(room: LiveRoom) {
        loadTask?.cancel()
        currentRoom = room
        LiveActivityManager.shared.start(room: room)
        Task { await BilibiliAPI.shared.reportRoomEntry(roomId: room.roomId) }
        errorMessage = nil
        isBuffering = true
        elapsedSeconds = 0
        retriedFreshURLs = false
        updateNowPlaying()
        loadTask = Task { [weak self] in
            guard let self else { return }
            // Fill in cover/title/online if the list row was thin.
            let enriched = await BilibiliAPI.shared.enrich(room: room)
            if Task.isCancelled { return }
            if self.currentRoom?.roomId == room.roomId {
                self.currentRoom = enriched
                if self.currentIndex < self.queue.count {
                    self.queue[self.currentIndex] = enriched
                }
                self.updateNowPlaying()
            }
            do {
                let candidates = try await BilibiliAPI.shared.playCandidates(roomId: room.roomId)
                if Task.isCancelled { return }
                self.candidates = candidates
                self.candidateIndex = 0
                self.startCurrentCandidate()
            } catch {
                if Task.isCancelled { return }
                self.isBuffering = false
                self.isPlaying = false
                self.errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    private func startCurrentCandidate() {
        guard candidateIndex < candidates.count else {
            handleStreamFailure()
            return
        }
        let candidate = candidates[candidateIndex]
        let asset = AVURLAsset(url: candidate.url, options: [
            "AVURLAssetHTTPHeaderFieldsKey": streamHeaders
        ])
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 8

        statusObservation?.invalidate()
        rateObservation?.invalidate()
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self else { return }
                if item.status == .failed {
                    self.handleStreamFailure()
                }
            }
        }

        if let player {
            player.replaceCurrentItem(with: item)
        } else {
            player = AVPlayer(playerItem: item)
            player?.automaticallyWaitsToMinimizeStalling = true
        }
        rateObservation = player?.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            Task { @MainActor in
                guard let self else { return }
                self.isBuffering = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
                self.isPlaying = player.timeControlStatus != .paused
                self.updateNowPlaying()
            }
        }
        configureAudioSession()
        player?.play()
        isPlaying = true
        isBuffering = true
        updateNowPlaying()
    }

    private func handleStreamFailure() {
        if candidateIndex + 1 < candidates.count {
            candidateIndex += 1
            startCurrentCandidate()
            return
        }
        // Signed stream URLs expire; fetch a fresh set once before giving up.
        if !retriedFreshURLs, let room = currentRoom {
            retriedFreshURLs = true
            loadTask?.cancel()
            loadTask = Task { [weak self] in
                guard let self else { return }
                if let fresh = try? await BilibiliAPI.shared.playCandidates(roomId: room.roomId),
                   !fresh.isEmpty, !Task.isCancelled {
                    self.candidates = fresh
                    self.candidateIndex = 0
                    self.startCurrentCandidate()
                } else {
                    self.isBuffering = false
                    self.isPlaying = false
                    self.errorMessage = "直播流断开了，点重试再试一次"
                }
            }
            return
        }
        isBuffering = false
        isPlaying = false
        errorMessage = "直播流断开了，点重试再试一次"
    }

    private func resumeAtLiveEdge() {
        guard let player, let item = player.currentItem else { return }
        if let range = item.seekableTimeRanges.last?.timeRangeValue {
            let edge = CMTimeRangeGetEnd(range)
            if edge.isValid, edge.seconds.isFinite {
                player.seek(to: edge, toleranceBefore: .zero, toleranceAfter: .zero)
            }
        }
        configureAudioSession()
        player.play()
        isPlaying = true
        LiveActivityManager.shared.setPlaying(true)
        updateNowPlaying()
    }

    /// Real frame from the live stream, for the lock-screen Live Activity.
    private func captureFrameJPEG() -> Data? {
        guard let item = player?.currentItem, let output = videoOutput else { return nil }
        let hostTime = output.itemTime(forHostTime: CACurrentMediaTime())
        guard let buffer = output.copyPixelBuffer(forItemTime: hostTime, itemTimeForDisplay: nil)
                ?? output.copyPixelBuffer(forItemTime: item.currentTime(), itemTimeForDisplay: nil)
        else { return nil }
        let ciImage = CIImage(cvPixelBuffer: buffer)
        guard let cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent) else { return nil }
        let image = UIImage(cgImage: cgImage)
        return LiveActivityManager.thumbnailJPEG(from: image, width: 110, maxBytes: 1900)
    }

    // MARK: - System integration

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(true)
    }

    @objc private func handleInterruption(_ notification: Notification) {
        guard let info = notification.userInfo,
              let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }
        if type == .ended,
           let optionsValue = info[AVAudioSessionInterruptionOptionKey] as? UInt,
           AVAudioSession.InterruptionOptions(rawValue: optionsValue).contains(.shouldResume),
           currentRoom != nil {
            resumeAtLiveEdge()
        }
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = true
        center.seekForwardCommand.isEnabled = false
        center.seekBackwardCommand.isEnabled = false
        center.changePlaybackPositionCommand.isEnabled = false

        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isPlaying else { return }
                self.toggle()
            }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying else { return }
                self.toggle()
            }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.toggle() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard let room = currentRoom else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: room.title,
            MPMediaItemPropertyArtist: room.uname,
            MPMediaItemPropertyAlbumTitle: room.areaName.isEmpty ? "bilibili直播" : room.areaName,
            MPNowPlayingInfoPropertyIsLiveStream: true,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        guard let coverURL = room.coverURL else { return }
        Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: coverURL),
                  let image = UIImage(data: data) else { return }
            await MainActor.run {
                guard let self, self.currentRoom?.roomId == room.roomId else { return }
                info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                MPNowPlayingInfoCenter.default().nowPlayingInfo = info
            }
        }
    }
}
