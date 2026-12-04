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
        guard var components = URLComponents(string: "https://api.music.apple.com/v1/\(clean)") else {
            throw APIError.invalidURL
        }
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
        // The configured Developer Token is source-origin locked. Both headers
        // are applied centrally so every catalog, /me, pagination, AMP and
        // lyrics request receives the same trusted web origin.
        request.setValue("https://music.apple.com", forHTTPHeaderField: "Origin")
        request.setValue("https://music.apple.com/", forHTTPHeaderField: "Referer")
        if user, let musicUserToken {
            request.setValue(musicUserToken, forHTTPHeaderField: "Music-User-Token")
        }
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }

        let started = Date()
        let (data, response) = try await session.data(for: request)
        let elapsed = Int(Date().timeIntervalSince(started) * 1000)
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        EngineBridge.shared.appendLog("API \(method) \(target.host ?? "?") \(http.statusCode) \(elapsed)ms")
        guard (200...299).contains(http.statusCode) else {
            let bodyText = String(data: data, encoding: .utf8) ?? ""
            EngineBridge.shared.appendLog("API response error status=\(http.statusCode) body=\(bodyText.prefix(400))")
            throw APIError.http(http.statusCode, String(bodyText.prefix(500)))
        }
        return data
    }

    private func request(
        path: String,
        method: String = "GET",
        query: [URLQueryItem] = [],
        body: Data? = nil,
        user: Bool = false,
        amp: Bool = false
    ) async throws -> Data {
        try await perform(
            makeURL(path, query: query, amp: amp || ["DELETE", "PATCH"].contains(method.uppercased())),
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

    private func pagedItems(
        path: String,
        query: [URLQueryItem] = [],
        user: Bool = false,
        pageLimit: Int = 30
    ) async throws -> [MusicItem] {
        var next = try makeURL(path, query: query)
        var seen = Set<String>()
        var result: [MusicItem] = []

        for page in 0..<pageLimit {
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
                let lhs = a.title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                let rhs = b.title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                if lhs == needle && rhs != needle { return true }
                if rhs == needle && lhs != needle { return false }
                if lhs.hasPrefix(needle) && !rhs.hasPrefix(needle) { return true }
                if rhs.hasPrefix(needle) && !lhs.hasPrefix(needle) { return false }
                return false
            }
        }
        return items
    }

    func charts(storefront: String = "cn", kinds: String = "songs,albums,playlists", limit: Int = 25) async throws -> [MusicItem] {
        try decodeItems(try await request(path: "catalog/\(storefront)/charts", query: [
            URLQueryItem(name: "types", value: kinds),
            URLQueryItem(name: "limit", value: String(limit))
        ]))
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
        if item.type == "library-songs" || item.type == "library-albums" {
            do {
                let kind = item.type == "library-songs" ? "songs" : "albums"
                let relation = try await request(path: "me/library/\(kind)/\(item.id)/catalog", user: true)
                if let first = try decodeItems(relation).first { return first }
            } catch {
                EngineBridge.shared.appendLog("library catalog relation failed id=\(item.id): \(error.localizedDescription)")
            }
        }
        let order = [currentStorefront, "cn", "us"].reduce(into: [String]()) {
            if !$0.contains($1) { $0.append($1) }
        }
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

    func stations(storefront: String = "cn") async throws -> [RadioStation] {
        let storefronts = [storefront, "us"].reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        var catalogItems: [MusicItem] = []
        var lastError: Error?
        for candidate in storefronts {
            do {
                let data = try await request(
                    path: "catalog/\(candidate)/stations",
                    query: [URLQueryItem(name: "filter[featured]", value: "apple-music-live-radio")]
                )
                let values = try decodeItems(data)
                EngineBridge.shared.appendLog("radio featured catalog storefront=\(candidate) count=\(values.count)")
                if !values.isEmpty { catalogItems = values; break }
            } catch {
                lastError = error
                EngineBridge.shared.appendLog("radio featured catalog failed storefront=\(candidate): \(error.localizedDescription)")
            }
        }

        var personal: [MusicItem] = []
        if musicUserToken != nil {
            do {
                let allRecommendations = try await recommendationGroups()
                personal = allRecommendations.flatMap(\.items).filter { $0.type.lowercased() == "stations" }
                // Some accounts expose stations in the raw recommendation relationship,
                // even when no station section is present in the home recommendation UI.
                if personal.isEmpty {
                    let values = try await pagedItems(path: "me/recommendations", user: true, pageLimit: 5)
                    personal = values.filter { $0.type.lowercased() == "stations" }
                }
            } catch {
                EngineBridge.shared.appendLog("radio personalized recommendation failed: \(error.localizedDescription)")
            }
        }

        var seen = Set<String>()
        let merged = (catalogItems + personal).filter { seen.insert($0.id).inserted }
        if merged.isEmpty, let lastError { throw lastError }
        return merged.map { RadioStation(id: $0.id, name: $0.title, artworkURL: $0.artworkURL, stationURL: $0.url) }
    }

    func recentlyPlayed() async throws -> [MusicItem] {
        var output: [MusicItem] = []
        do {
            let resources = try await pagedItems(
                path: "me/recent/played",
                query: [
                    URLQueryItem(name: "limit", value: "10"),
                    URLQueryItem(name: "types", value: "albums,library-albums,playlists,library-playlists,stations")
                ],
                user: true,
                pageLimit: 3
            )
            output.append(contentsOf: resources)
        } catch {
            EngineBridge.shared.appendLog("recently played resources failed: \(error.localizedDescription)")
        }

        do {
            let tracks = try await pagedItems(
                path: "me/recent/played/tracks",
                query: [
                    URLQueryItem(name: "limit", value: "30"),
                    URLQueryItem(name: "types", value: "songs,library-songs")
                ],
                user: true,
                pageLimit: 3
            )
            output.append(contentsOf: tracks)
        } catch {
            EngineBridge.shared.appendLog("recently played tracks failed: \(error.localizedDescription)")
        }

        var seen = Set<String>()
        return output.filter { seen.insert($0.id).inserted }
    }

    func heavyRotation() async throws -> [MusicItem] {
        try await pagedItems(
            path: "me/history/heavy-rotation",
            query: [URLQueryItem(name: "limit", value: "30")],
            user: true,
            pageLimit: 5
        )
    }

    private func recommendationMusicItem(_ raw: [String: Any]) -> MusicItem? {
        guard let id = raw["id"] as? String, let type = raw["type"] as? String else { return nil }
        let attributes = raw["attributes"] as? [String: Any] ?? [:]
        let artwork = attributes["artwork"] as? [String: Any]
        let artworkRaw = artwork?["url"] as? String
        let artworkURL = artworkRaw.flatMap { value -> URL? in
            URL(string: value.replacingOccurrences(of: "{w}", with: "600")
                .replacingOccurrences(of: "{h}", with: "600")
                .replacingOccurrences(of: "{f}", with: "jpg"))
        }
        let title = (attributes["name"] as? String)
            ?? (attributes["title"] as? String)
            ?? "未知项目"
        let duration = (attributes["durationInMillis"] as? NSNumber)?.intValue
        let video = ((attributes["editorialVideo"] as? [String: Any])?["motionArtwork"] as? [String: Any])?["sources"] as? [[String: Any]]
        let videoURL = video?.first?["src"] as? String
        return MusicItem(
            id: id,
            type: type,
            title: title,
            artistName: attributes["artistName"] as? String ?? "",
            albumName: attributes["albumName"] as? String ?? "",
            artworkURL: artworkURL,
            durationMillis: duration,
            url: (attributes["url"] as? String).flatMap(URL.init(string:)),
            isrc: attributes["isrc"] as? String,
            editorialVideoURL: videoURL.flatMap(URL.init(string:))
        )
    }

    func recommendationGroups() async throws -> [MusicRecommendationGroup] {
        let data = try await request(
            path: "me/recommendations",
            query: [URLQueryItem(name: "include", value: "contents")],
            user: true
        )
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let recommendations = root["data"] as? [[String: Any]] else {
            throw APIError.invalidResponse
        }

        var groups: [MusicRecommendationGroup] = []
        for recommendation in recommendations {
            guard let id = recommendation["id"] as? String else { continue }
            let attributes = recommendation["attributes"] as? [String: Any] ?? [:]
            let titleObject = attributes["title"] as? [String: Any]
            let reasonObject = attributes["reason"] as? [String: Any]
            let title = titleObject?["stringForDisplay"] as? String
                ?? attributes["title"] as? String
                ?? "为你推荐"
            let reason = reasonObject?["stringForDisplay"] as? String
                ?? reasonObject?["standard"] as? String
                ?? (attributes["reason"] as? String)
            let relationships = recommendation["relationships"] as? [String: Any]
            let contents = relationships?["contents"] as? [String: Any]
            let rawItems = contents?["data"] as? [[String: Any]] ?? []
            var items = rawItems.compactMap { recommendationMusicItem($0) }

            // Embedded relationship data is normally populated. If Apple returns
            // identifier-only resources, fetch the documented contents relation.
            if items.isEmpty {
                do {
                    let relationData = try await request(
                        path: "me/recommendations/\(id)/contents",
                        query: [URLQueryItem(name: "limit", value: "10")],
                        user: true
                    )
                    if let relation = try JSONSerialization.jsonObject(with: relationData) as? [String: Any],
                       let values = relation["data"] as? [[String: Any]] {
                        items = values.compactMap { recommendationMusicItem($0) }
                    }
                } catch {
                    EngineBridge.shared.appendLog("recommendation contents failed id=\(id): \(error.localizedDescription)")
                }
            }

            if !items.isEmpty {
                groups.append(MusicRecommendationGroup(id: id, title: title, reason: reason, items: items))
            }
        }
        EngineBridge.shared.appendLog("recommendation groups loaded count=\(groups.count)")
        return groups
    }

    func recommendations() async throws -> [MusicItem] {
        let groups = try await recommendationGroups()
        return groups.flatMap(\.items)
    }

    func libraryItems(kind: String) async throws -> [MusicItem] {
        try await pagedItems(path: "me/library/\(kind)", query: [URLQueryItem(name: "limit", value: "100")], user: true)
    }

    private func likedIDs(path: String, items: [MusicItem]) async -> Set<String> {
        guard !items.isEmpty else { return [] }
        var liked = Set<String>()
        let ids = items.map(\.id)
        for start in stride(from: 0, to: ids.count, by: 50) {
            let batch = Array(ids[start..<min(start + 50, ids.count)])
            do {
                let data = try await request(
                    path: "me/ratings/\(path)",
                    query: [URLQueryItem(name: "ids", value: batch.joined(separator: ","))],
                    user: true
                )
                guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let values = root["data"] as? [[String: Any]] else { continue }
                for value in values {
                    let id = value["id"] as? String ?? ""
                    let attributes = value["attributes"] as? [String: Any] ?? [:]
                    let rating = (attributes["value"] as? NSNumber)?.intValue ?? 0
                    if rating == 1 && !id.isEmpty { liked.insert(id) }
                }
            } catch {
                EngineBridge.shared.appendLog("ratings \(path) batch failed: \(error.localizedDescription)")
            }
        }
        return liked
    }

    /// Fetch ratings using the typed library endpoints. Apple requires IDs for
    /// these collection endpoints; the old bare /me/ratings path is not valid.
    func ratedItems(
        librarySongs: [MusicItem],
        libraryAlbums: [MusicItem],
        libraryPlaylists: [MusicItem]
    ) async -> [MusicItem] {
        async let songIDs = likedIDs(path: "library-songs", items: librarySongs)
        async let albumIDs = likedIDs(path: "library-albums", items: libraryAlbums)
        async let playlistIDs = likedIDs(path: "library-playlists", items: libraryPlaylists)
        let likedSongs = await songIDs
        let likedAlbums = await albumIDs
        let likedPlaylists = await playlistIDs
        var seen = Set<String>()
        return (librarySongs.filter { likedSongs.contains($0.id) }
            + libraryAlbums.filter { likedAlbums.contains($0.id) }
            + libraryPlaylists.filter { likedPlaylists.contains($0.id) })
            .filter { seen.insert($0.id).inserted }
    }

    func createPlaylist(name: String, description: String = "") async throws -> String {
        let body = try JSONSerialization.data(withJSONObject: ["attributes": ["name": name, "description": description]])
        return try decodeItems(try await request(path: "me/library/playlists", method: "POST", body: body, user: true)).first?.id ?? ""
    }

    func addSongs(_ ids: [String], to playlistID: String) async throws {
        guard !ids.isEmpty else { return }
        let body = try JSONSerialization.data(withJSONObject: ["data": ids.map { ["id": $0, "type": "songs"] }])
        _ = try await request(path: "me/library/playlists/\(playlistID)/tracks", method: "POST", body: body, user: true)
    }

    func addSongs(_ items: [MusicItem], to playlistID: String, storefront: String = "cn") async throws {
        var ids: [String] = []
        for item in items {
            if item.type == "library-songs" || item.id.hasPrefix("i.") {
                guard let resolved = await resolveCatalogID(item, currentStorefront: storefront) else {
                    EngineBridge.shared.appendLog("playlist batch add skipped unresolved library song id=\(item.id)")
                    continue
                }
                ids.append(resolved.id)
            } else {
                ids.append(item.id)
            }
        }
        guard !items.isEmpty else { return }
        guard !ids.isEmpty else { throw APIError.noCatalogMatches }
        try await addSongs(ids, to: playlistID)
    }

    func removeSong(_ id: String, from playlistID: String) async throws {
        _ = try await request(path: "me/library/playlists/\(playlistID)/tracks/\(id)", method: "DELETE", user: true)
    }

    func deletePlaylist(_ id: String) async throws {
        _ = try await request(path: "me/library/playlists/\(id)", method: "DELETE", user: true)
    }

    func setRating(itemID: String, type: String, liked: Bool) async throws {
        let isLibrary = type.hasPrefix("library-") || itemID.hasPrefix("i.") || itemID.hasPrefix("p.")
        let normalized = type.replacingOccurrences(of: "library-", with: "")
        let ratingType = isLibrary ? "library-\(normalized)" : normalized
        let path = "me/ratings/\(ratingType)/\(itemID)"
        if liked {
            let body = try JSONSerialization.data(withJSONObject: ["type": "rating", "attributes": ["value": 1]])
            _ = try await request(path: path, method: "PUT", body: body, user: true)
        } else {
            _ = try await request(path: path, method: "DELETE", user: true)
        }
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

    private func catalogSongForLyrics(_ song: MusicItem, storefront: String) async throws -> MusicItem {
        if song.type == "library-songs" || song.id.hasPrefix("i.") {
            do {
                let data = try await request(path: "me/library/songs/\(song.id)/catalog", user: true)
                if let catalogSong = try decodeItems(data).first { return catalogSong }
            } catch {
                EngineBridge.shared.appendLog("lyrics library-to-catalog resolution failed: \(error.localizedDescription)")
            }
            if !song.title.isEmpty {
                let candidates = try await search("\(song.title) \(song.artistName)", category: .songs, storefront: storefront, limit: 10)
                if let match = candidates.first { return match }
            }
            throw APIError.notFound
        }
        return song
    }

    private func ttmlStrings(in value: Any, output: inout [String]) {
        if let string = value as? String {
            if string.localizedCaseInsensitiveContains("<tt") { output.append(string) }
            return
        }
        if let dictionary = value as? [String: Any] {
            for nested in dictionary.values { ttmlStrings(in: nested, output: &output) }
        } else if let array = value as? [Any] {
            for nested in array { ttmlStrings(in: nested, output: &output) }
        }
    }

    private func parseAppleLyrics(_ data: Data) -> [LyricsLine]? {
        if let raw = String(data: data, encoding: .utf8), raw.localizedCaseInsensitiveContains("<tt") {
            let parsed = TTMLParser.parse(raw)
            if !parsed.isEmpty { return parsed }
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) else { return nil }
        var candidates: [String] = []
        ttmlStrings(in: object, output: &candidates)
        for xml in candidates {
            let parsed = TTMLParser.parse(xml)
            if !parsed.isEmpty { return parsed }
        }
        return nil
    }

    private func parseLRCLyrics(_ object: [String: Any]) -> [LyricsLine] {
        if let synced = object["syncedLyrics"] as? String, !synced.isEmpty {
            let pattern = #"^\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\](.*)$"#
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
            var result: [LyricsLine] = []
            for rawLine in synced.components(separatedBy: .newlines) {
                let range = NSRange(rawLine.startIndex..., in: rawLine)
                guard let match = regex.firstMatch(in: rawLine, range: range),
                      let minuteRange = Range(match.range(at: 1), in: rawLine),
                      let secondRange = Range(match.range(at: 2), in: rawLine),
                      let textRange = Range(match.range(at: 4), in: rawLine),
                      let minutes = Double(rawLine[minuteRange]),
                      let seconds = Double(rawLine[secondRange]) else { continue }
                var fraction = 0.0
                if let fractionRange = Range(match.range(at: 3), in: rawLine) {
                    let rawFraction = String(rawLine[fractionRange])
                    fraction = (Double(rawFraction) ?? 0) / pow(10, Double(rawFraction.count))
                }
                let text = String(rawLine[textRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    result.append(LyricsLine(id: result.count, start: minutes * 60 + seconds + fraction, text: text))
                }
            }
            if !result.isEmpty { return result.sorted { $0.start < $1.start }.enumerated().map { LyricsLine(id: $0.offset, start: $0.element.start, text: $0.element.text) } }
        }

        if let plain = object["plainLyrics"] as? String, !plain.isEmpty {
            return plain.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .enumerated()
                .map { LyricsLine(id: $0.offset, start: 0, text: $0.element) }
        }
        return []
    }

    private func lrclibLyrics(for song: MusicItem) async throws -> [LyricsLine] {
        guard !song.title.isEmpty, !song.artistName.isEmpty,
              var components = URLComponents(string: "https://lrclib.net/api/get") else {
            throw APIError.notFound
        }
        var query = [
            URLQueryItem(name: "track_name", value: song.title),
            URLQueryItem(name: "artist_name", value: song.artistName)
        ]
        if !song.albumName.isEmpty { query.append(URLQueryItem(name: "album_name", value: song.albumName)) }
        if song.durationSeconds > 1 { query.append(URLQueryItem(name: "duration", value: String(Int(song.durationSeconds.rounded())))) }
        components.queryItems = query
        guard let url = components.url else { throw APIError.invalidURL }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 12
        request.setValue("AoiMusic/1.0 (iOS lyrics lookup)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        guard (200...299).contains(http.statusCode) else {
            EngineBridge.shared.appendLog("LRCLIB lookup status=\(http.statusCode)")
            throw APIError.notFound
        }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw APIError.invalidResponse }
        let lines = parseLRCLyrics(object)
        guard !lines.isEmpty else { throw APIError.notFound }
        EngineBridge.shared.appendLog("LRCLIB lyrics matched title=\(song.title)")
        return lines
    }

    func lyrics(for song: MusicItem, storefront: String = "cn") async throws -> [LyricsLine] {
        let catalogSong = try await catalogSongForLyrics(song, storefront: storefront)
        let id = catalogSong.id

        // 1) The richer syllable-synced endpoint is an authenticated AMP route.
        if musicUserToken != nil {
            do {
                let data = try await request(
                    path: "catalog/\(storefront)/songs/\(id)/syllable-lyrics",
                    query: [URLQueryItem(name: "extend", value: "ttmlLocalizations")],
                    user: true,
                    amp: true
                )
                if let lines = parseAppleLyrics(data), !lines.isEmpty { return lines }
            } catch {
                EngineBridge.shared.appendLog("Apple syllable lyrics failed: \(error.localizedDescription)")
            }
        }

        // 2) Catalog song with the lyrics relationship included.
        do {
            let data = try await request(
                path: "catalog/\(storefront)/songs/\(id)",
                query: [URLQueryItem(name: "include", value: "lyrics")]
            )
            if let lines = parseAppleLyrics(data), !lines.isEmpty { return lines }
        } catch {
            EngineBridge.shared.appendLog("Apple catalog lyrics include failed: \(error.localizedDescription)")
        }

        // 3) Legacy line-lyrics relationship fallback on AMP and public catalog.
        for useAMP in [true, false] {
            do {
                let data = try await request(
                    path: "catalog/\(storefront)/songs/\(id)/lyrics",
                    query: [URLQueryItem(name: "extend", value: "ttmlLocalizations")],
                    user: useAMP,
                    amp: useAMP
                )
                if let lines = parseAppleLyrics(data), !lines.isEmpty { return lines }
            } catch {
                EngineBridge.shared.appendLog("Apple line lyrics fallback failed amp=\(useAMP): \(error.localizedDescription)")
            }
        }

        // 4) Public lyrics database fallback, matched by title, artist and duration.
        do { return try await lrclibLyrics(for: catalogSong) }
        catch { EngineBridge.shared.appendLog("all lyrics sources exhausted song=\(id)") }
        throw APIError.notFound
    }
}

enum APIError: LocalizedError {
    case invalidURL, invalidResponse, notFound, missingDeveloperToken, requiresAuthorization, noCatalogMatches, http(Int, String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "无效的 Apple Music API URL"
        case .invalidResponse: return "Apple Music 返回了无效响应"
        case .notFound: return "暂无歌词"
        case .missingDeveloperToken: return "缺少 AOI Developer Token，请检查应用配置"
        case .requiresAuthorization: return "请先连接 Apple Music 账号"
        case .noCatalogMatches: return "所选资料库歌曲中没有可添加到歌单的目录曲目"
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

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        if elementName == "p" {
            active = true
            text = ""
            start = Self.seconds(attributeDict["begin"] ?? attributeDict["start"] ?? "0")
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if active { text += string }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        if elementName == "p" {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { output.append(LyricsLine(id: output.count, start: start, text: value)) }
            active = false
        }
    }

    private static func seconds(_ raw: String) -> Double {
        let value = raw.replacingOccurrences(of: "s", with: "")
        if value.contains(":") {
            return value.split(separator: ":").compactMap { Double($0) }.reduce(0) { $0 * 60 + $1 }
        }
        return Double(value) ?? 0
    }
}
