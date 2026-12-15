import Foundation
import ActivityKit

struct DanmuLine: Codable, Hashable {
    var text: String
    var avatarJPEG: Data?
}

struct LiveActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var uname: String
        var messages: [DanmuLine]
        var onlineText: String
        var isPlaying: Bool
        var coverJPEG: Data?
    }

    var roomId: Int
}
