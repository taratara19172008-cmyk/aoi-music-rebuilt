import Foundation
import ActivityKit
import UIKit

/// Lock-screen Live Activity showing the latest danmaku on a Bilibili-blue
/// liquid glass card. Updates are throttled to a few seconds apart.
@MainActor
final class LiveActivityManager {
    static let shared = LiveActivityManager()

    private var activity: Activity<LiveActivityAttributes>?
    private var room: LiveRoom?
    private var messages: [String] = []
    private var onlineText = ""
    private var isPlaying = true
    private var coverJPEG: Data?
    private var lastUpdate = Date.distantPast
    private var pendingUpdate: Task<Void, Never>?
    private let danmaku = DanmakuClient()
    var danmuUID = 0

    private init() {
        danmaku.onMessage = { [weak self] line in
            guard let self else { return }
            self.messages.append(line)
            if self.messages.count > 3 {
                self.messages.removeFirst(self.messages.count - 3)
            }
            self.scheduleUpdate()
        }
        danmaku.onWatchedCount = { [weak self] count in
            guard let self else { return }
            self.onlineText = Self.formatCount(count) + " 人气"
            self.scheduleUpdate()
        }
    }

    func start(room: LiveRoom) {
        self.room = room
        messages = ["弹幕连接中…"]
        onlineText = room.online > 0 ? room.onlineText + " 人气" : ""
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
            let state = currentState()
            do {
                activity = try Activity.request(
                    attributes: attributes,
                    content: ActivityContent(state: state, staleDate: nil),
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

    func end() {
        danmaku.stop()
        pendingUpdate?.cancel()
        room = nil
        Task {
            await activity?.end(nil, dismissalPolicy: .immediate)
            activity = nil
        }
    }

    private func currentState() -> LiveActivityAttributes.ContentState {
        LiveActivityAttributes.ContentState(
            title: room?.title ?? "直播",
            uname: room?.uname ?? "",
            messages: messages,
            onlineText: onlineText,
            isPlaying: isPlaying,
            coverJPEG: coverJPEG
        )
    }

    private func scheduleUpdate(force: Bool = false) {
        guard activity != nil else { return }
        let elapsed = Date().timeIntervalSince(lastUpdate)
        if force || elapsed >= 4 {
            pendingUpdate?.cancel()
            pushUpdate()
            return
        }
        guard pendingUpdate == nil else { return }
        let delay = 4 - elapsed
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
            await activity.update(ActivityContent(state: state, staleDate: nil))
        }
    }

    private func fetchCover(room: LiveRoom) {
        guard let url = room.coverURL else { return }
        Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = UIImage(data: data) else { return }
            let thumbnail = Self.thumbnailJPEG(from: image)
            await MainActor.run {
                guard let self, self.room?.roomId == room.roomId else { return }
                self.coverJPEG = thumbnail
                self.scheduleUpdate(force: true)
            }
        }
    }

    /// Tiny JPEG that keeps the whole content state within ActivityKit limits.
    private static func thumbnailJPEG(from image: UIImage) -> Data? {
        let targetWidth: CGFloat = 96
        let scale = targetWidth / max(image.size.width, 1)
        let size = CGSize(width: targetWidth, height: max(1, image.size.height * scale))
        let renderer = UIGraphicsImageRenderer(size: size)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        var quality: CGFloat = 0.45
        while quality >= 0.15 {
            if let data = resized.jpegData(compressionQuality: quality), data.count <= 2800 {
                return data
            }
            quality -= 0.1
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
