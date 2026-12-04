import Foundation
import WidgetKit
import CoreFoundation

struct WidgetPlaybackSnapshot: Codable {
    var title: String
    var artist: String
    var artworkURL: String?
    var isPlaying: Bool
    var updatedAt: Date
    static let empty = WidgetPlaybackSnapshot(title: "AoiMusic", artist: "Apple Music", artworkURL: nil, isPlaying: false, updatedAt: .distantPast)
}
enum WidgetPlaybackCommand: String { case toggle, next, previous }
enum WidgetSharedStore {
    static let appGroup = "group.c2bb27f0fc08e2b5.1"
    static let snapshotKey = "aoi.widget.snapshot"
    static let commandKey = "aoi.widget.pendingCommand"
    static let notificationName = "com.aoimusic.widget.command" as CFString
    static var defaults: UserDefaults? { UserDefaults(suiteName: appGroup) }
    static func write(_ value: WidgetPlaybackSnapshot) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults?.set(data, forKey: snapshotKey)
        WidgetCenter.shared.reloadAllTimelines()
    }
    static func read() -> WidgetPlaybackSnapshot {
        guard let data = defaults?.data(forKey: snapshotKey), let value = try? JSONDecoder().decode(WidgetPlaybackSnapshot.self, from: data) else { return .empty }
        return value
    }
    static func enqueue(_ command: WidgetPlaybackCommand) {
        defaults?.set(command.rawValue, forKey: commandKey)
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(notificationName), nil, nil, true)
    }
    static func takeCommand() -> WidgetPlaybackCommand? {
        guard let raw = defaults?.string(forKey: commandKey) else { return nil }
        defaults?.removeObject(forKey: commandKey)
        return WidgetPlaybackCommand(rawValue: raw)
    }
}
