import Foundation
import ActivityKit
import UIKit

/// Lock-screen Live Activity: Bilibili-blue liquid glass card, large layout,
/// latest danmaku with sender avatars, and a real frame grabbed from the
/// live stream refreshed every few seconds (Live Activities cannot play
/// video, so the frame updates as a still image).
@MainActor
final class LiveActivityManager {
    static let shared = LiveActivityManager()

    /// Set by LivePlayer; returns a small JPEG of the current stream frame.
    var frameProvider: (() -> Data?)?

    private var activity: Activity<LiveActivityAttributes>?
    private var room: LiveRoom?
    private var messages: [DanmuLine] = []
    private var onlineText = ""
    private var isPlaying = true
    private var coverJPEG: Data?
    private var lastUpdate = Date.distantPast
    private var pendingUpdate: Task<Void, Never>?
    private var frameTimer: Timer?
    private var avatarCache: [URL: Data] = [:]
    private let danmaku = DanmakuClient()
    var danmuUID = 0

    private init() {
        danmaku.onMessage = { [weak self] event in
            guard let self else { return }
            self.messages.append(DanmuLine(text: event.text, avatarJPEG: nil))
            if self.messages.count > 4 {
                self.messages.removeFirst(self.messages.count - 4)
            }
            if let faceURL = event.faceURL {
                self.fetchAvatar(url: faceURL, forText: event.text)
            }
            self.scheduleUpdate()
        }
        danmaku.onStatus = { [weak self] status in
            guard let self else { return }
            if self.messages.count == 1,
               self.messages[0].text.hasPrefix("弹幕") {
                self.messages[0] = DanmuLine(text: status, avatarJPEG: nil)
                self.scheduleUpdate(force: true)
            }
        }
        danmaku.onWatchedCount = { [weak self] count in
            guard let self else { return }
            self.onlineText = Self.formatCount(count) + " 人"
            self.scheduleUpdate()
        }
    }

    func start(room: LiveRoom) {
        self.room = room
        messages = [DanmuLine(text: "弹幕连接中…", avatarJPEG: nil)]
        onlineText = room.online > 0 ? room.onlineText + " 人" : ""
        isPlaying = true
        coverJPEG = nil
        danmaku.start(roomId: room.roomId, uid: danmuUID)
        fetchCover(room: room)

        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        Task {
            if let existing = activity {
                await existing.end(nil, dismissalPolicy: .immediate)
                activity = nil
            }
            let attributes = LiveActivityAttributes(roomId: room.roomId)
            do {
                activity = try Activity.request(
                    attributes: attributes,
                    content: ActivityContent(state: currentState(), staleDate: Date(timeIntervalSinceNow: 90)),
                    pushType: nil
                )
                lastUpdate = Date()
            } catch {
                activity = nil
            }
        }
    }

    func setPlaying(_ playing: Bool) {
        isPlaying = playing
        scheduleUpdate(force: true)
    }

    func endAll() {
        danmaku.stop()
        Task {
            for act in Activity<LiveActivityAttributes>.activities {
                await act.end(nil, dismissalPolicy: .immediate)
            }
            activity = nil
        }
    }

    func end() {
        danmaku.stop()
        frameTimer?.invalidate()
        frameTimer = nil
        pendingUpdate?.cancel()
        room = nil
        Task {
            await activity?.end(nil, dismissalPolicy: .immediate)
            activity = nil
        }
    }

    // MARK: - Live frame

    private func startFrameTimer() {
        frameTimer?.invalidate()
        frameTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying else { return }
                if let frame = self.frameProvider?() {
                    self.coverJPEG = frame
                    self.scheduleUpdate()
                } else if let room = self.room {
                    self.fetchCover(room: room, force: true)
                }
            }
        }
    }

    private func fetchCover(room: LiveRoom, force: Bool = false) {
        Task { [weak self] in
            guard let url = room.coverURL,
                  let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = UIImage(data: data),
                  let jpeg = Self.thumbnailJPEG(from: image, width: 110, maxBytes: 1900) else { return }
            await MainActor.run {
                guard let self, self.room?.roomId == room.roomId, force || self.coverJPEG == nil else { return }
                self.coverJPEG = jpeg
                self.scheduleUpdate(force: true)
            }
        }
    }

    // MARK: - Avatars

    private func fetchAvatar(url: URL, forText text: String) {
        if let cached = avatarCache[url] {
            attachAvatar(cached, forText: text)
            return
        }
        Task { [weak self] in
            var request = URLRequest(url: url)
            request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
            guard let (data, _) = try? await URLSession.shared.data(for: request),
                  let image = UIImage(data: data),
                  let jpeg = Self.thumbnailJPEG(from: image, width: 36, maxBytes: 340) else { return }
            await MainActor.run {
                guard let self else { return }
                self.avatarCache[url] = jpeg
                if self.avatarCache.count > 60 { self.avatarCache.removeAll() }
                self.attachAvatar(jpeg, forText: text)
            }
        }
    }

    private func attachAvatar(_ jpeg: Data, forText text: String) {
        guard let index = messages.lastIndex(where: { $0.text == text && $0.avatarJPEG == nil }) else { return }
        messages[index].avatarJPEG = jpeg
        scheduleUpdate()
    }

    // MARK: - Updates

    private func currentState() -> LiveActivityAttributes.ContentState {
        // Keep the whole state within ActivityKit's size budget: drop the
        // oldest avatars first if images grow too large.
        var lines = messages
        var imageBytes = (coverJPEG?.count ?? 0) + lines.reduce(0) { $0 + ($1.avatarJPEG?.count ?? 0) }
        var index = 0
        while imageBytes > 3300, index < lines.count {
            if let avatar = lines[index].avatarJPEG {
                imageBytes -= avatar.count
                lines[index].avatarJPEG = nil
            }
            index += 1
        }
        return LiveActivityAttributes.ContentState(
            title: room?.title ?? "直播",
            uname: room?.uname ?? "",
            messages: lines,
            onlineText: onlineText,
            isPlaying: isPlaying,
            coverJPEG: coverJPEG
        )
    }

    private func scheduleUpdate(force: Bool = false) {
        guard activity != nil else { return }
        let elapsed = Date().timeIntervalSince(lastUpdate)
        if force || elapsed >= 1.2 {
            pendingUpdate?.cancel()
            pendingUpdate = nil
            pushUpdate()
            return
        }
        guard pendingUpdate == nil else { return }
        let delay = 1.2 - elapsed
        pendingUpdate = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.pendingUpdate = nil
            self.pushUpdate()
        }
    }

    private func pushUpdate() {
        guard let activity else { return }
        lastUpdate = Date()
        let state = currentState()
        Task {
            await activity.update(ActivityContent(state: state, staleDate: Date(timeIntervalSinceNow: 90)))
        }
    }

    static func thumbnailJPEG(from image: UIImage, width: CGFloat, maxBytes: Int) -> Data? {
        var targetWidth = width
        while targetWidth >= 24 {
            let scale = targetWidth / max(image.size.width, 1)
            let size = CGSize(width: targetWidth, height: max(1, image.size.height * scale))
            let renderer = UIGraphicsImageRenderer(size: size)
            let resized = renderer.image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
            var quality: CGFloat = 0.5
            while quality >= 0.1 {
                if let data = resized.jpegData(compressionQuality: quality), data.count <= maxBytes {
                    return data
                }
                quality -= 0.1
            }
            targetWidth *= 0.75
        }
        return nil
    }

    private static func formatCount(_ count: Int) -> String {
        if count >= 10000 {
            return String(format: "%.1f万", Double(count) / 10000.0)
        }
        return "\(count)"
    }
}
