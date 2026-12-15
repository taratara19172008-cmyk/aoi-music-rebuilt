import Foundation
import ActivityKit

struct LiveActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var uname: String
        var messages: [String]
        var onlineText: String
        var isPlaying: Bool
        var coverJPEG: Data?
    }

    var roomId: Int
}
