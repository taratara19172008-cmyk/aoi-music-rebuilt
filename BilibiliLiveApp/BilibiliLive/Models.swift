import Foundation

struct LiveRoom: Identifiable, Equatable, Hashable {
    let roomId: Int
    let uid: Int
    let uname: String
    let title: String
    let cover: String
    let face: String
    var online: Int
    let areaName: String
    var isLive: Bool = true

    var id: Int { roomId }

    var coverURL: URL? { Self.normalizedURL(cover) }
    var faceURL: URL? { Self.normalizedURL(face) }
    var webURL: URL? { URL(string: "https://live.bilibili.com/\(roomId)") }

    var onlineText: String {
        if online >= 10000 {
            let value = Double(online) / 10000.0
            return String(format: "%.1f万", value)
        }
        return "\(online)"
    }

    static func normalizedURL(_ raw: String) -> URL? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return nil }
        if value.hasPrefix("//") { value = "https:" + value }
        if value.hasPrefix("http://") { value = "https://" + value.dropFirst("http://".count) }
        // Ask the CDN for a reasonably sized image instead of the original.
        if value.contains("hdslb.com"), !value.contains("@") {
            value += "@672w_378h_1c.webp"
        }
        return URL(string: value)
    }
}

struct BiliUser: Equatable {
    let mid: Int
    let uname: String
    let face: String
    var faceURL: URL? { LiveRoom.normalizedURL(face) }
}

enum BiliError: LocalizedError {
    case message(String)
    case notLoggedIn
    case noPlayableStream

    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        case .notLoggedIn: return "还没有登录"
        case .noPlayableStream: return "没有拿到可播放的直播流"
        }
    }
}
