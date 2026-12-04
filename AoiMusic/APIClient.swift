import Foundation

@MainActor
final class APIClient {
    static let shared = APIClient()
    private var musicUserToken: String?
    private let session: URLSession

    private var developerToken: String {
        let token = Bundle.main.object(forInfoDictionaryKey: "AOIDeveloperToken") as? String ?? ""
        return token.hasPrefix("__AOI_") ? "" : token
    }

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 25
        config.waitsForConnectivity = true
        session = URLSession(configuration: config)
    }

    func setMusicUserToken(_ token: String?) {
        let trimmed = token?.trimmingCharacters(in: .whitespacesAndNewlines)
        musicUserToken = (trimmed?.isEmpty == false) ? trimmed : nil
    }

    private func makeURL(_ path: String, query: [URLQueryItem] = [], amp: Bool = false) throws -> URL {
        let clean = path.hasPrefix("/") ? String(path.dropFirst()) : path
        guard var components = URLComponents(string: "https://api.music.apple.com/v1/\(clean)") else { throw APIError.invalidURL }
        if amp { components.host = "amp-api.music.apple.com" }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw APIError.invalidURL }
        return url
    }

    private func perform(_ input: URL, method: String = "GET", body: Data? = nil, user: Bool = false) async throws -> Data {
        guard !developerToken.isEmpty else { throw APIError.missingDeveloperToken }
        if user && musicUserToken == nil { throw APIError.requiresAuthorization }

        var target = input
        if ["DELETE", "PATCH"].contains(method.uppercased()), target.host == "api.music.apple.com",
           let components = URLComponents(url: target, resolvingAgainstBaseURL: false) {
            var changed = components
            changed.host = "amp-api.music.apple.com"
            if let value = changed.url { target = value }
        }

        var request = URLRequest(url: target)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("Bearer \(developerToken)", forHTTPHeaderField: "Authorization")
        // This Developer Token is source-origin locked. These headers are
        // required on every native Apple Music API request, including catalog,
        // library pagination, lyrics and AMP mutations.
        request.setValue("https://music.apple.com", forHTTPHeaderField: "Origin")
        request.setValue("https://music.apple.com/", forHTTPHeaderField: "Referer")
        if user, let musicUserToken {
            request.setValue(musicUserToken, forHTTPHeaderField: "Music-User-Token")
        }
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }

        let start = Date()
        let (data, response) = try await session.data(for: request)
        let elapsed = Int(Date().timeIntervalSince(start) * 1000)
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        EngineBridge.shared.appendLog("API \(method) \(target.host ?? "?") \(http.statusCode) \(elapsed)ms")
        guard (200...299).contains(http.statusCode) else {
            let bodyText = String(data: data, encoding: .utf8) ?? ""
            EngineBridge.shared.appendLog("API response error status=\(http.statusCode) body=\(bodyText.prefix(400))")
            throw APIError.http(http.statusCode, String(bodyText.prefix(500)))
        }
        return data
    }

    private func request(path: String, method: String = "GET", query: [URLQueryItem] = [], body: Data? = nil, user: Bool = false) async throws -> Data {
        try await perform(
            makeURL(path, query: query, amp: ["DELETE", "PATCH"].contains(method.uppercased())),
            method: method,
            body: body,
            user: user
        )
    }

    private func decodeItems(_ data: Data) throws -> [MusicItem] {
        let value = try JSONDecoder().decode(MusicAPIEnvelope.self, from: data)
        if let data = value.data { return data.map { $0.item() } }
        return (value.results ?? [:]).values.flatMap { $0.data ?? [] }.map { $0.item() }
    }

    private func pagedItems(path: String, query: [URLQueryItem] = [], user: Bool = false, limit: Int = 30) async throws -> [MusicItem] {
        var next = try makeURL(path, query: query)
        var seen = Set<String>()
        var result: [MusicItem] = []
        for page in 0..<limit {
            let data = try await perform(next, user: user)
            let envelope = try JSONDecoder().decode(MusicAPIEnvelope.self, from: data)
            result.append(contentsOf: (envelope.data ?? []).map { $0.item() })
            guard let raw = envelope.next,
                  let url = URL(string: raw, relativeTo: next)?.absoluteURL,
                  !seen.contains(url.absoluteString) else { break }
            seen.insert(url.absoluteString)
            next = url
            EngineBridge.shared.appendLog("API pagination \(path) page=\(page + 2)")
        }
        return result
    }

    func search(_ term: String, category: SearchCategory = .all, storefront: String = "cn", limit: Int = 25) async throws -> [MusicItem] {
        let types = category.apiType ?? "songs,albums,artists,playlists"
        let data = try await request(path: "catalog/\(storefront)/search", query: [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "types", value: types),
            URLQueryItem(name: "limit", value: String(limit))
        ])
        var items = try decodeItems(data)
        if category == .artists {
            let needle = term.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            items.sort { a, b in
                let x = a.title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                let y = b.title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                if x == needle && y != needle { return true }
                if y == needle && x != needle { return false }
                if x.hasPrefix(needle) && !y.hasPrefix(needle) { return true }
                if y.hasPrefix(needle) && !x.hasPrefix(needle) { return false }
                return false
            }
        }
        return items
    }

    func charts(storefront: String = "cn", kinds: String = "songs,albums,playlists", limit: Int = 25) async throws -> [MusicItem] {
        try decodeItems(try await request(path: "catalog/\(storefront)/charts", query: [URLQueryItem(name: "types", value: kinds), URLQueryItem(name: "limit", value: String(limit))]))
    }

    func catalogItem(id: String, type: String, storefronts: [String] = ["cn", "us"]) async throws -> MusicItem? {
        let cleanType = type.replacingOccurrences(of: "library-", with: "")
        for store in storefronts {
            do {
                let data = try await request(path: "catalog/\(store)/\(cleanType)/\(id)")
                if let first = try decodeItems(data).first { return first }
            } catch { continue }
        }
        return nil
    }

    func resolveCatalogID(_ item: MusicItem, currentStorefront: String) async -> MusicItem? {
        let order = [currentStorefront, "cn", "us"].reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return try? await catalogItem(id: item.id, type: item.type, storefronts: order)
    }

    func albumTracks(_ id: String, storefront: String = "cn") async throws -> [MusicItem] {
        try await pagedItems(path: "catalog/\(storefront)/albums/\(id)/tracks", query: [URLQueryItem(name: "limit", value: "100")])
    }

    func playlistTracks(_ id: String) async throws -> [MusicItem] {
        try await pagedItems(path: "me/library/playlists/\(id)/tracks", query: [URLQueryItem(name: "limit", value: "100")], user: true)
    }

    func catalogPlaylistTracks(_ id: String, storefront: String = "cn") async throws -> [MusicItem] {
        try await pagedItems(path: "catalog/\(storefront)/playlists/\(id)/tracks", query: [URLQueryItem(name: "limit", value: "100")])
    }

    func artistTopSongs(_ id: String, storefront: String = "cn") async throws -> [MusicItem] {
        try decodeItems(try await request(path: "catalog/\(storefront)/artists/\(id)/view/top-songs", query: [URLQueryItem(name: "limit", value: "25")]))
    }

    func artistAlbums(_ id: String, storefront: String = "cn") async throws -> [MusicItem] {
        try decodeItems(try await request(path: "catalog/\(storefront)/artists/\(id)/albums", query: [URLQueryItem(name: "limit", value: "50")]))
    }

    /// Loads public Apple Music Live Radio first from the active storefront,
    /// then from US when the active storefront has no featured stations.
    /// Personalized station recommendations are an optional addition and are
    /// queried only when a non-empty Music-User-Token is available.
    func stations(storefront: String = "cn") async throws -> [RadioStation] {
        let storefronts = [storefront, "us"].reduce(into: [String]()) { result, value in
            if !value.isEmpty && !result.contains(value) { result.append(value) }
        }

        var catalogItems: [MusicItem] = []
        var lastCatalogError: Error?

        for candidate in storefronts {
            do {
                let data = try await request(
                    path: "catalog/\(candidate)/stations",
                    query: [URLQueryItem(name: "filter[featured]", value: "apple-music-live-radio")]
                )
                let items = try decodeItems(data)
                EngineBridge.shared.appendLog("radio featured catalog storefront=\(candidate) count=\(items.count)")
                if !items.isEmpty {
                    catalogItems = items
                    break
                }
            } catch {
                lastCatalogError = error
                EngineBridge.shared.appendLog("radio featured catalog failed storefront=\(candidate): \(error.localizedDescription)")
            }
        }

        var personalizedStations: [MusicItem] = []
        if musicUserToken != nil {
            do {
                let recommendations = try await pagedItems(
                    path: "me/recommendations",
                    query: [URLQueryItem(name: "limit", value: "100")],
                    user: true
                )
                personalizedStations = recommendations.filter { $0.type.lowercased() == "stations" }
                EngineBridge.shared.appendLog("radio personalized stations count=\(personalizedStations.count)")
            } catch {
                // A stale or unavailable personal recommendation feed must not
                // hide public catalog stations that were already loaded.
                EngineBridge.shared.appendLog("radio personalized recommendations failed: \(error.localizedDescription)")
            }
        } else {
            EngineBridge.shared.appendLog("radio personalized recommendations skipped: no Music-User-Token")
        }

        var seen = Set<String>()
        let merged = (catalogItems + personalizedStations).filter { seen.insert($0.id).inserted }
        let stations = merged.map {
            RadioStation(id: $0.id, name: $0.title, artworkURL: $0.artworkURL, stationURL: $0.url)
        }

        if stations.isEmpty, let lastCatalogError { throw lastCatalogError }
        return stations
    }

    func recentlyPlayed() async throws -> [MusicItem] { try await pagedItems(path: "me/recent/played", query: [URLQueryItem(name: "limit", value: "100")], user: true) }
    func recommendations() async throws -> [MusicItem] { try await pagedItems(path: "me/recommendations", query: [URLQueryItem(name: "limit", value: "100")], user: true) }
    func libraryItems(kind: String) async throws -> [MusicItem] { try await pagedItems(path: "me/library/\(kind)", query: [URLQueryItem(name: "limit", value: "100")], user: true) }

    func createPlaylist(name: String, description: String = "") async throws -> String {
        let body = try JSONSerialization.data(withJSONObject: ["attributes": ["name": name, "description": description]])
        return try decodeItems(try await request(path: "me/library/playlists", method: "POST", body: body, user: true)).first?.id ?? ""
    }

    func addSongs(_ ids: [String], to playlistID: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["data": ids.map { ["id": $0, "type": "songs"] }])
        _ = try await request(path: "me/library/playlists/\(playlistID)/tracks", method: "POST", body: body, user: true)
    }

    func removeSong(_ id: String, from playlistID: String) async throws {
        _ = try await request(path: "me/library/playlists/\(playlistID)/tracks/\(id)", method: "DELETE", user: true)
    }

    func deletePlaylist(_ id: String) async throws { _ = try await request(path: "me/library/playlists/\(id)", method: "DELETE", user: true) }
    func ratedItems() async throws -> [MusicItem] { try await pagedItems(path: "me/ratings", query: [URLQueryItem(name: "limit", value: "100")], user: true) }

    func setRating(itemID: String, type: String, liked: Bool) async throws {
        let normalized = type.replacingOccurrences(of: "library-", with: "")
        let path = "me/ratings/\(normalized)/\(itemID)"
        if liked {
            let body = try JSONSerialization.data(withJSONObject: ["type": "ratings", "attributes": ["value": 1]])
            _ = try await request(path: path, method: "PUT", body: body, user: true)
        } else { _ = try await request(path: path, method: "DELETE", user: true) }
    }

    func motionArtworkURL(for item: MusicItem, storefront: String = "cn") async -> URL? {
        do {
            let data = try await request(path: "catalog/\(storefront)/\(item.type)/\(item.id)", query: [URLQueryItem(name: "include", value: "editorialVideo")])
            return try decodeItems(data).first?.editorialVideoURL ?? item.editorialVideoURL
        } catch {
            EngineBridge.shared.appendLog("motion lookup failed: \(error.localizedDescription)")
            return item.editorialVideoURL
        }
    }

    func lyrics(for song: MusicItem, storefront: String = "cn") async throws -> [LyricsLine] {
        var last: Error = APIError.notFound
        for host in ["api.music.apple.com", "amp-api.music.apple.com"] {
            do {
                var components = URLComponents(string: "https://\(host)/v1/catalog/\(storefront)/songs/\(song.id)/lyrics")!
                components.queryItems = [URLQueryItem(name: "format", value: "ttml")]
                let data = try await perform(components.url!)
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    let values = json["lines"] as? [[String: Any]] ?? json["data"] as? [[String: Any]] ?? []
                    let parsed = values.enumerated().compactMap { index, value -> LyricsLine? in
                        guard let text = value["text"] as? String else { return nil }
                        return LyricsLine(id: index, start: value["startTime"] as? Double ?? value["start"] as? Double ?? 0, text: text)
                    }
                    if !parsed.isEmpty { return parsed }
                }
                if let xml = String(data: data, encoding: .utf8), xml.contains("<tt") {
                    let parsed = TTMLParser.parse(xml)
                    if !parsed.isEmpty { return parsed }
                }
            } catch { last = error }
        }
        throw last
    }
}

enum APIError: LocalizedError {
    case invalidURL, invalidResponse, notFound, missingDeveloperToken, requiresAuthorization, http(Int, String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "无效的 Apple Music API URL"
        case .invalidResponse: return "Apple Music 返回了无效响应"
        case .notFound: return "没有找到可用歌词"
        case .missingDeveloperToken: return "缺少 AOI Developer Token，请检查应用配置"
        case .requiresAuthorization: return "请先连接 Apple Music 账号"
        case .http(let code, _): return "Apple Music 请求暂时失败（\(code)）"
        }
    }
}

private final class TTMLParser: NSObject, XMLParserDelegate {
    private var output: [LyricsLine] = []
    private var text = ""
    private var start: Double = 0
    private var active = false

    static func parse(_ xml: String) -> [LyricsLine] {
        let delegate = TTMLParser()
        let parser = XMLParser(data: Data(xml.utf8))
        parser.delegate = delegate
        _ = parser.parse()
        return delegate.output
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        if elementName == "p" {
            active = true
            text = ""
            start = Self.seconds(attributeDict["begin"] ?? attributeDict["start"] ?? "0")
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { if active { text += string } }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "p" {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { output.append(LyricsLine(id: output.count, start: start, text: value)) }
            active = false
        }
    }

    private static func seconds(_ raw: String) -> Double {
        let value = raw.replacingOccurrences(of: "s", with: "")
        if value.contains(":") { return value.split(separator: ":").compactMap { Double($0) }.reduce(0) { $0 * 60 + $1 } }
        return Double(value) ?? 0
    }
}
