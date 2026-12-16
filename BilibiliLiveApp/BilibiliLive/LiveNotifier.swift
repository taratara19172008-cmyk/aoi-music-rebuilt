import Foundation
import BackgroundTasks
import UserNotifications

/// Go-live notifications for followed streamers.
/// iOS decides when background refresh runs, so checks are periodic,
/// not instant like the official app's server push.
@MainActor
final class LiveNotifier {
    static let shared = LiveNotifier()
    static let taskIdentifier = "com.tara.bilibililive.refresh"
    private let knownKey = "knownLiveRoomIds"

    func requestPermission() {
        UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    /// Remember currently-live followed rooms so only new go-lives notify.
    func noteKnownLive(_ rooms: [LiveRoom]) {
        UserDefaults.standard.set(rooms.map(\.roomId), forKey: knownKey)
    }

    func registerBackgroundTask(cookieProvider: @escaping () -> String) {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.taskIdentifier, using: nil
        ) { task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self.scheduleBackgroundCheck()
            let work = Task {
                let ok = await self.check(cookie: cookieProvider())
                refresh.setTaskCompleted(success: ok)
            }
            refresh.expirationHandler = { work.cancel() }
        }
    }

    func scheduleBackgroundCheck() {
        let request = BGAppRefreshTaskRequest(identifier: Self.taskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    @discardableResult
    func check(cookie: String) async -> Bool {
        guard !cookie.isEmpty else { return false }
        BilibiliAPI.shared.cookie = cookie
        guard let rooms = try? await BilibiliAPI.shared.followingRooms() else { return false }
        let known = Set(UserDefaults.standard.array(forKey: knownKey) as? [Int] ?? [])
        for room in rooms where !known.contains(room.roomId) {
            notify(room)
        }
        noteKnownLive(rooms)
        return true
    }

    private func notify(_ room: LiveRoom) {
        let content = UNMutableNotificationContent()
        content.title = "\(room.uname) 开播了"
        content.body = room.title
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "live-\(room.roomId)-\(Int(Date().timeIntervalSince1970))",
            content: content,
            trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
