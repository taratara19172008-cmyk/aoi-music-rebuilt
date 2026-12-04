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
        let attributes = attributes
        let artwork = attributes?.artwork?.url.flatMap { raw -> URL? in
            URL(string: raw.replacingOccurrences(of: "{w}", with: "600").replacingOccurrences(of: "{h}", with: "600").replacingOccurrences(of: "{f}", with: "jpg"))
        }
        let video = attributes?.editorialVideo?.motionArtwork?.sources?.first?.src.flatMap(URL.init(string:))
        return MusicItem(
            id: id,
            type: type,
            title: attributes?.name ?? attributes?.title ?? "未知项目",
            artistName: attributes?.artistName ?? "",
            albumName: attributes?.albumName ?? "",
            artworkURL: artwork,
            durationMillis: attributes?.durationInMillis,
            url: attributes?.url.flatMap(URL.init(string:)),
            isrc: attributes?.isrc,
            editorialVideoURL: video
        )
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

struct MusicRecommendationGroup: Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var reason: String?
    var items: [MusicItem]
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
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { value = NSNull() }
        else if let decoded = try? container.decode(Bool.self) { value = decoded }
        else if let decoded = try? container.decode(Int.self) { value = decoded }
        else if let decoded = try? container.decode(Double.self) { value = decoded }
        else if let decoded = try? container.decode(String.self) { value = decoded }
        else if let decoded = try? container.decode([String: AnyCodable].self) { value = decoded }
        else if let decoded = try? container.decode([AnyCodable].self) { value = decoded }
        else { value = NSNull() }
    }
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch value {
        case is NSNull: try container.encodeNil()
        case let value as Bool: try container.encode(value)
        case let value as Int: try container.encode(value)
        case let value as Double: try container.encode(value)
        case let value as String: try container.encode(value)
        case let value as [String: AnyCodable]: try container.encode(value)
        case let value as [AnyCodable]: try container.encode(value)
        default: try container.encodeNil()
        }
    }
    var stringValue: String? { value as? String }
    var intValue: Int? { value as? Int }
    var doubleValue: Double? { value as? Double }
    var boolValue: Bool? { value as? Bool }
    static func == (lhs: AnyCodable, rhs: AnyCodable) -> Bool { String(describing: lhs.value) == String(describing: rhs.value) }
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
