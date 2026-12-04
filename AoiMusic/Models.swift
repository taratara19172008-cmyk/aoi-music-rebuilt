import Foundation

struct MusicItem: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var type: String
    var title: String
    var artistName: String = ""
    var albumName: String = ""
    var artworkURL: URL?
    var durationMillis: Int?
    var url: URL?
    var isrc: String?
    var editorialVideoURL: URL?
    var durationSeconds: Double { Double(durationMillis ?? 0) / 1000 }
    var isPlayableSong: Bool { type == "songs" || type == "library-songs" }
}

struct MusicAPIEnvelope: Decodable {
    let data: [MusicResourceDTO]?
    let results: [String: MusicSearchResultDTO]?
    let next: String?
}

struct MusicSearchResultDTO: Decodable {
    let data: [MusicResourceDTO]?
    let next: String?
}

struct MusicResourceDTO: Decodable {
    let id: String
    let type: String
    let href: String?
    let attributes: MusicAttributesDTO?

    func item() -> MusicItem {
        let a = attributes
        let art = a?.artwork?.url.flatMap { raw -> URL? in
            URL(string: raw.replacingOccurrences(of: "{w}", with: "600")
                .replacingOccurrences(of: "{h}", with: "600")
                .replacingOccurrences(of: "{f}", with: "jpg"))
        }
        let video = a?.editorialVideo?.motionArtwork?.sources?.first?.src.flatMap(URL.init(string:))
        return MusicItem(id: id, type: type, title: a?.name ?? a?.title ?? "未知项目",
                         artistName: a?.artistName ?? "", albumName: a?.albumName ?? "",
                         artworkURL: art, durationMillis: a?.durationInMillis,
                         url: a?.url.flatMap(URL.init(string:)), isrc: a?.isrc,
                         editorialVideoURL: video)
    }
}

struct MusicAttributesDTO: Decodable {
    let name: String?
    let title: String?
    let artistName: String?
    let albumName: String?
    let durationInMillis: Int?
    let url: String?
    let isrc: String?
    let artwork: ArtworkDTO?
    let editorialVideo: EditorialVideoDTO?
}
struct ArtworkDTO: Decodable { let url: String? }
struct EditorialVideoDTO: Decodable { let motionArtwork: MotionArtworkDTO? }
struct MotionArtworkDTO: Decodable { let sources: [MotionSourceDTO]? }
struct MotionSourceDTO: Decodable { let src: String? }

struct RadioStation: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var artworkURL: URL?
    var stationURL: URL?
}
struct LyricsLine: Identifiable, Hashable {
    var id: Int
    var start: TimeInterval
    var text: String
}
struct SearchHistoryEntry: Codable, Identifiable, Hashable {
    var id: String { item.id }
    var item: MusicItem
    var usedAt: Date
}
struct AIRecommendation: Codable, Identifiable, Hashable {
    var id: String { item.id }
    var item: MusicItem
    var reason: String = ""
}
struct EngineMessage: Identifiable, Equatable {
    var id = UUID()
    var type: String
    var payload: [String: AnyCodable] = [:]
    var string: String { payload["message"]?.stringValue ?? payload["text"]?.stringValue ?? "" }
}

struct AnyCodable: Codable, Equatable {
    let value: Any
    init(_ value: Any) { self.value = value }
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { value = NSNull() }
        else if let v = try? c.decode(Bool.self) { value = v }
        else if let v = try? c.decode(Int.self) { value = v }
        else if let v = try? c.decode(Double.self) { value = v }
        else if let v = try? c.decode(String.self) { value = v }
        else if let v = try? c.decode([String: AnyCodable].self) { value = v }
        else if let v = try? c.decode([AnyCodable].self) { value = v }
        else { value = NSNull() }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch value {
        case is NSNull: try c.encodeNil()
        case let v as Bool: try c.encode(v)
        case let v as Int: try c.encode(v)
        case let v as Double: try c.encode(v)
        case let v as String: try c.encode(v)
        case let v as [String: AnyCodable]: try c.encode(v)
        case let v as [AnyCodable]: try c.encode(v)
        default: try c.encodeNil()
        }
    }
    var stringValue: String? { value as? String }
    var intValue: Int? { value as? Int }
    var doubleValue: Double? { value as? Double }
    var boolValue: Bool? { value as? Bool }
    static func == (lhs: AnyCodable, rhs: AnyCodable) -> Bool {
        String(describing: lhs.value) == String(describing: rhs.value)
    }
}

enum LibrarySection: String, CaseIterable, Identifiable {
    case playlists, songs, artists
    var id: String { rawValue }
    var displayName: String { AoiStrings.value(rawValue) }
}
enum SearchCategory: String, CaseIterable, Identifiable {
    case all, songs, albums, artists, playlists
    var id: String { rawValue }
    var displayName: String { AoiStrings.value(rawValue) }
    var apiType: String? { self == .all ? nil : rawValue }
}
