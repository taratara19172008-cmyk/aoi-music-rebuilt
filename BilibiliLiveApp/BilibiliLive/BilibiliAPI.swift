import Foundation
import CryptoKit

@MainActor
final class BilibiliAPI {
    static let shared = BilibiliAPI()

    /// Synced from SessionStore. Contains SESSDATA etc. when logged in.
    var cookie: String = ""

    private let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Safari/605.1.15"
    var buvid3: String {
        for part in buvidCookie.split(separator: ";") {
            let kv = part.trimmingCharacters(in: .whitespaces).split(separator: "=", maxSplits: 1)
            if kv.count == 2, kv[0] == "buvid3" { return String(kv[1]) }
        }
        return ""
    }

    private var buvidCookie: String {
        get { UserDefaults.standard.string(forKey: "bili.buvidCookie") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "bili.buvidCookie") }
    }

    private init() {}

    // MARK: - Request plumbing

    private func makeRequest(_ url: URL, referer: String = "https://live.bilibili.com/") -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.httpShouldHandleCookies = false
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        var cookies: [String] = []
        if !buvidCookie.isEmpty { cookies.append(buvidCookie) }
        if !cookie.isEmpty { cookies.append(cookie) }
        if !cookies.isEmpty {
            request.setValue(cookies.joined(separator: "; "), forHTTPHeaderField: "Cookie")
        }
        return request
    }

    private func getJSON(_ urlString: String, referer: String = "https://live.bilibili.com/") async throws -> [String: Any] {
        guard let url = URL(string: urlString) else { throw BiliError.message("接口地址无效") }
        let (data, response) = try await URLSession.shared.data(for: makeRequest(url, referer: referer))
        if let http = response as? HTTPURLResponse, http.statusCode == 412 {
            throw BiliError.message("被 B 站风控拦截了（412），稍后再试")
        }
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any] else {
            throw BiliError.message("接口返回了看不懂的数据")
        }
        if let code = dict["code"] as? Int, code != 0 {
            let message = (dict["message"] as? String) ?? (dict["msg"] as? String) ?? "接口错误"
            if code == -101 { throw BiliError.notLoggedIn }
            if code == -352 { throw BiliError.message("被 B 站风控校验拦下了（-352），稍后再试") }
            throw BiliError.message("\(message)（\(code)）")
        }
        return dict
    }

    /// Fetch and persist buvid3/buvid4 fingerprint cookies. List endpoints
    /// tend to answer -352 without them.
    func ensureBuvid() async {
        if buvidCookie.contains("buvid3=") { return }
        guard let dict = try? await getJSON("https://api.bilibili.com/x/frontend/finger/spi",
                                            referer: "https://www.bilibili.com/"),
              let data = dict["data"] as? [String: Any] else { return }
        var parts: [String] = []
        if let b3 = data["b_3"] as? String, !b3.isEmpty { parts.append("buvid3=\(b3)") }
        if let b4 = data["b_4"] as? String, !b4.isEmpty { parts.append("buvid4=\(b4)") }
        if !parts.isEmpty { buvidCookie = parts.joined(separator: "; ") }
    }

    // MARK: - Room parsing (tolerant of the several response shapes)

    private func intValue(_ value: Any?) -> Int {
        if let number = value as? NSNumber { return number.intValue }
        if let string = value as? String { return Int(string) ?? 0 }
        return 0
    }

    private func stringValue(_ dict: [String: Any], _ keys: [String]) -> String {
        for key in keys {
            if let value = dict[key] as? String, !value.isEmpty { return stripHTML(value) }
        }
        return ""
    }

    private func stripHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
    }

    private func makeRoom(from dict: [String: Any], includeOffline: Bool = false) -> LiveRoom? {
        let roomId = intValue(dict["roomid"] ?? dict["room_id"] ?? dict["roomId"])
        guard roomId > 0 else { return nil }
        var isLive = true
        if let status = dict["live_status"] as? NSNumber, status.intValue != 1 {
            if !includeOffline { return nil }
            isLive = false
        }
        let uname = stringValue(dict, ["uname", "name", "nickname", "anchor_name"])
        let title = stringValue(dict, ["title", "room_title"])
        guard !uname.isEmpty || !title.isEmpty else { return nil }
        let online = 0
        return LiveRoom(
            roomId: roomId,
            uid: intValue(dict["uid"] ?? dict["mid"]),
            uname: uname.isEmpty ? "主播" : uname,
            title: title.isEmpty ? "直播间" : title,
            cover: stringValue(dict, ["cover", "user_cover", "room_cover", "keyframe", "system_cover", "pic"]),
            face: stringValue(dict, ["face", "avatar", "uface", "anchor_face"]),
            online: online,
            areaName: stringValue(dict, ["area_v2_name", "area_name", "cateName", "parent_area_name", "area"]),
            isLive: isLive
        )
    }

    /// Walk any JSON tree and collect every dict that looks like a live room,
    /// keeping the most complete copy of each room.
    func extractRooms(from value: Any, includeOffline: Bool = false) -> [LiveRoom] {
        var found: [Int: LiveRoom] = [:]
        var order: [Int] = []
        func completeness(_ room: LiveRoom) -> Int {
            (room.cover.isEmpty ? 0 : 2) + (room.face.isEmpty ? 0 : 2) + (room.online > 0 ? 1 : 0)
        }
        func walk(_ node: Any) {
            if let dict = node as? [String: Any] {
                if let room = makeRoom(from: dict, includeOffline: includeOffline) {
                    if let existing = found[room.roomId] {
                        if completeness(room) > completeness(existing) {
                            found[room.roomId] = room
                        }
                    } else {
                        found[room.roomId] = room
                        order.append(room.roomId)
                    }
                }
                for child in dict.values { walk(child) }
            } else if let array = node as? [Any] {
                for child in array { walk(child) }
            }
        }
        walk(value)
        return order.compactMap { found[$0] }
    }

    // MARK: - Lists

    func recommendedRooms() async throws -> [LiveRoom] {
        await ensureBuvid()
        let urls = [
            "https://api.live.bilibili.com/xlive/web-interface/v1/second/getUserRecommend?page=1&page_size=30&platform=web",
            "https://api.live.bilibili.com/xlive/web-interface/v1/webMain/getList?platform=web",
            "https://api.live.bilibili.com/xlive/web-interface/v1/second/getList?platform=web&parent_area_id=0&area_id=0&sort_type=online&page=1&page_size=30"
        ]
        var lastError: Error?
        for url in urls {
            do {
                let dict = try await getJSON(url)
                let rooms = extractRooms(from: dict["data"] ?? dict)
                if !rooms.isEmpty { return rooms }
            } catch {
                lastError = error
            }
        }
        throw lastError ?? BiliError.message("推荐直播加载失败")
    }

    func followingRooms() async throws -> [LiveRoom] {
        guard cookie.contains("SESSDATA=") else { throw BiliError.notLoggedIn }
        await ensureBuvid()
        var merged: [Int: LiveRoom] = [:]
        var order: [Int] = []
        // hit_ab=false: first 10 with full fields (cover/online).
        // hit_ab=true: every followed room that is live, thinner fields.
        for hitAB in ["false", "true"] {
            let url = "https://api.live.bilibili.com/xlive/web-ucenter/v1/xfetter/GetWebList?hit_ab=\(hitAB)"
            guard let dict = try? await getJSON(url) else { continue }
            for room in extractRooms(from: dict["data"] ?? dict) {
                if let existing = merged[room.roomId] {
                    if existing.cover.isEmpty && !room.cover.isEmpty {
                        merged[room.roomId] = room
                    }
                } else {
                    merged[room.roomId] = room
                    order.append(room.roomId)
                }
            }
        }
        return order.compactMap { merged[$0] }
    }

    // MARK: - Search (WBI signed)

    private static let mixinKeyEncTab = [
        46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35,
        27, 43, 5, 49, 33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13,
        37, 48, 7, 16, 24, 55, 40, 61, 26, 17, 0, 1, 60, 51, 30, 4,
        22, 25, 54, 21, 56, 59, 6, 63, 57, 62, 11, 36, 20, 34, 44, 52
    ]

    private func wbiKeys(forceRefresh: Bool = false) async throws -> (img: String, sub: String) {
        let defaults = UserDefaults.standard
        if !forceRefresh,
           let img = defaults.string(forKey: "bili.wbi.img"),
           let sub = defaults.string(forKey: "bili.wbi.sub"),
           Date().timeIntervalSince1970 - defaults.double(forKey: "bili.wbi.time") < 86400 {
            return (img, sub)
        }
        let dict = try await getJSON("https://api.bilibili.com/x/web-interface/nav",
                                     referer: "https://www.bilibili.com/")
        guard let data = dict["data"] as? [String: Any],
              let wbi = data["wbi_img"] as? [String: Any],
              let imgURL = wbi["img_url"] as? String,
              let subURL = wbi["sub_url"] as? String else {
            throw BiliError.message("拿不到搜索签名密钥")
        }
        func key(from url: String) -> String {
            let file = (url as NSString).lastPathComponent
            return (file as NSString).deletingPathExtension
        }
        let img = key(from: imgURL)
        let sub = key(from: subURL)
        defaults.set(img, forKey: "bili.wbi.img")
        defaults.set(sub, forKey: "bili.wbi.sub")
        defaults.set(Date().timeIntervalSince1970, forKey: "bili.wbi.time")
        return (img, sub)
    }

    private func wbiSignedURL(base: String, params: [String: String], forceRefresh: Bool = false) async throws -> String {
        let keys = try await wbiKeys(forceRefresh: forceRefresh)
        let raw = keys.img + keys.sub
        let mixin = String(Self.mixinKeyEncTab.prefix(32).compactMap { index -> Character? in
            guard index < raw.count else { return nil }
            return raw[raw.index(raw.startIndex, offsetBy: index)]
        })
        var all = params
        all["wts"] = String(Int(Date().timeIntervalSince1970))
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.~"))
        let query = all.keys.sorted().map { key -> String in
            let filtered = (all[key] ?? "").filter { !"!'()*".contains($0) }
            let encoded = filtered.addingPercentEncoding(withAllowedCharacters: allowed) ?? filtered
            return "\(key)=\(encoded)"
        }.joined(separator: "&")
        let digest = Insecure.MD5.hash(data: Data((query + mixin).utf8))
        let wrid = digest.map { String(format: "%02x", $0) }.joined()
        return "\(base)?\(query)&w_rid=\(wrid)"
    }

    func searchRooms(keyword: String) async throws -> [LiveRoom] {
        await ensureBuvid()
        let base = "https://api.bilibili.com/x/web-interface/wbi/search/type"
        func fetch(_ type: String, force: Bool) async throws -> [LiveRoom] {
            let url = try await wbiSignedURL(
                base: base,
                params: ["search_type": type, "keyword": keyword, "page": "1"],
                forceRefresh: force)
            let dict = try await getJSON(url, referer: "https://search.bilibili.com/")
            return extractRooms(from: dict["data"] ?? dict, includeOffline: true)
        }
        var rooms: [LiveRoom] = []
        do {
            rooms += try await fetch("live_room", force: false)
            rooms += (try? await fetch("live_user", force: false)) ?? []
        } catch {
            rooms += try await fetch("live_room", force: true)
            rooms += (try? await fetch("live_user", force: true)) ?? []
        }
        var seen = Set<Int>()
        return rooms.filter { seen.insert($0.roomId).inserted }
            .sorted { $0.isLive && !$1.isLive }
    }

    /// True current online viewers. NOTE: getInfoByRoom's room_info.online
    /// and Room/get_info's data.online are popularity (人气值), NOT viewers,
    /// despite the field name. The real online count is getOnlineGoldRank's
    /// onlineNum (same magnitude as danmaku ONLINE_RANK_COUNT). Returns 0
    /// when unknown; callers must show nothing rather than fall back to
    /// popularity.
    func onlineCount(roomId: Int, uid: Int = 0) async -> Int {
        var ruid = uid
        if ruid <= 0 {
            guard let dict = try? await getJSON("https://api.live.bilibili.com/xlive/web-room/v1/index/getInfoByRoom?room_id=\(roomId)"),
                  let data = dict["data"] as? [String: Any] else { return 0 }
            if let info = data["room_info"] as? [String: Any] { ruid = intValue(info["uid"]) }
            if ruid <= 0, let anchor = data["anchor_info"] as? [String: Any],
               let base = anchor["base_info"] as? [String: Any] { ruid = intValue(base["uid"]) }
            guard ruid > 0 else { return 0 }
        }
        guard let dict = try? await getJSON("https://api.live.bilibili.com/xlive/general-interface/v1/rank/getOnlineGoldRank?ruid=\(ruid)&roomId=\(roomId)&page=1&pageSize=1"),
              let data = dict["data"] as? [String: Any] else { return 0 }
        return intValue(data["onlineNum"])
    }

    func followedUIDs(vmid: Int) async -> Set<Int> {
        var result: Set<Int> = []
        for page in 1...20 {
            guard let dict = try? await getJSON("https://api.bilibili.com/x/relation/followings?vmid=\(vmid)&pn=\(page)&ps=50&order=desc"),
                  let data = dict["data"] as? [String: Any],
                  let list = data["list"] as? [[String: Any]], !list.isEmpty else { break }
            for item in list { let mid = intValue(item["mid"]); if mid != 0 { result.insert(mid) } }
            if list.count < 50 { break }
        }
        return result
    }

    /// Follow (act 1) or unfollow (act 2) a streamer. Needs login.
    func setFollowing(uid: Int, follow: Bool) async -> Bool {
        var csrf = ""
        for part in cookie.split(separator: ";") {
            let kv = part.trimmingCharacters(in: .whitespaces).split(separator: "=", maxSplits: 1)
            if kv.count == 2, kv[0] == "bili_jct" { csrf = String(kv[1]) }
        }
        guard !csrf.isEmpty, uid > 0,
              let url = URL(string: "https://api.bilibili.com/x/relation/modify") else { return false }
        var request = makeRequest(url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = "fid=\(uid)&act=\(follow ? 1 : 2)&re_src=11&csrf=\(csrf)".data(using: .utf8)
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let code = dict["code"] as? NSNumber else { return false }
        return code.intValue == 0
    }

    // MARK: - Room info / play URL

    /// Enrich a room with cover/title/online from get_info (also resolves
    /// whether it is still live). Returns the enriched room.
    func enrich(room: LiveRoom) async -> LiveRoom {
        guard let dict = try? await getJSON(
            "https://api.live.bilibili.com/room/v1/Room/get_info?room_id=\(room.roomId)"),
              let data = dict["data"] as? [String: Any] else { return room }
        let cover = stringValue(data, ["user_cover", "keyframe", "cover"])
        let title = stringValue(data, ["title"])
        // data["online"] here is popularity, not viewers; fetch true online.
        let trueOnline = await onlineCount(roomId: room.roomId,
                                           uid: room.uid != 0 ? room.uid : intValue(data["uid"]))
        return LiveRoom(
            roomId: room.roomId,
            uid: room.uid != 0 ? room.uid : intValue(data["uid"]),
            uname: room.uname,
            title: title.isEmpty ? room.title : title,
            cover: cover.isEmpty ? room.cover : cover,
            face: room.face,
            online: trueOnline > 0 ? trueOnline : room.online,
            areaName: room.areaName
        )
    }

    struct PlayCandidate {
        let url: URL
        let format: String
        let qn: Int
    }

    func playCandidates(roomId: Int) async throws -> [PlayCandidate] {
        await ensureBuvid()
        let url = "https://api.live.bilibili.com/xlive/web-room/v2/index/getRoomPlayInfo"
            + "?room_id=\(roomId)&protocol=0,1&format=0,1,2&codec=0,1&qn=150&platform=web&ptype=8"
        let dict = try await getJSON(url)
        guard let data = dict["data"] as? [String: Any] else { throw BiliError.noPlayableStream }
        if let liveStatus = data["live_status"] as? NSNumber, liveStatus.intValue != 1 {
            throw BiliError.message("主播已经下播了")
        }
        guard let playurlInfo = data["playurl_info"] as? [String: Any],
              let playurl = playurlInfo["playurl"] as? [String: Any],
              let streams = playurl["stream"] as? [[String: Any]] else {
            throw BiliError.noPlayableStream
        }
        var candidates: [PlayCandidate] = []
        for stream in streams where (stream["protocol_name"] as? String) == "http_hls" {
            for format in (stream["format"] as? [[String: Any]]) ?? [] {
                let formatName = format["format_name"] as? String ?? ""
                guard formatName == "ts" || formatName == "fmp4" else { continue }
                for codec in (format["codec"] as? [[String: Any]]) ?? [] {
                    let codecName = codec["codec_name"] as? String ?? ""
                    guard codecName == "avc" || codecName == "hevc" else { continue }
                    let baseURL = codec["base_url"] as? String ?? ""
                    let qn = intValue(codec["current_qn"])
                    for info in (codec["url_info"] as? [[String: Any]]) ?? [] {
                        let host = info["host"] as? String ?? ""
                        let extra = info["extra"] as? String ?? ""
                        if let url = URL(string: host + baseURL + extra) {
                            candidates.append(PlayCandidate(url: url, format: formatName, qn: qn))
                        }
                    }
                }
            }
        }
        // Prefer ts over fmp4 for AVPlayer live compatibility.
        candidates.sort { a, b in
            if a.format != b.format { return a.format == "ts" }
            return false
        }
        if candidates.isEmpty { throw BiliError.noPlayableStream }
        return candidates
    }

    // MARK: - Danmaku

    struct DanmuInfo {
        let token: String
        let url: URL
    }

    func danmuInfo(roomId: Int) async throws -> DanmuInfo {
        await ensureBuvid()
        let base = "https://api.live.bilibili.com/xlive/web-room/v1/index/getDanmuInfo"
        let params = ["id": String(roomId), "type": "0"]
        var dict: [String: Any]
        do {
            let url = try await wbiSignedURL(base: base, params: params)
            dict = try await getJSON(url)
        } catch {
            do {
                let url = try await wbiSignedURL(base: base, params: params, forceRefresh: true)
                dict = try await getJSON(url)
            } catch {
                dict = try await getJSON("\(base)?id=\(roomId)&type=0")
            }
        }
        guard let data = dict["data"] as? [String: Any],
              let token = data["token"] as? String, !token.isEmpty else {
            throw BiliError.message("弹幕连接信息获取失败")
        }
        var host = "broadcastlv.chat.bilibili.com"
        var port = 443
        if let hosts = data["host_list"] as? [[String: Any]], let first = hosts.first {
            if let h = first["host"] as? String, !h.isEmpty { host = h }
            if let p = (first["wss_port"] as? NSNumber)?.intValue, p > 0 { port = p }
        }
        guard let url = URL(string: "wss://\(host):\(port)/sub") else {
            throw BiliError.message("弹幕服务器地址无效")
        }
        return DanmuInfo(token: token, url: url)
    }

    /// Report entering the room so the live shows up in the account's
    /// Bilibili watch history. Needs login (bili_jct csrf).
    func reportRoomEntry(roomId: Int) async {
        var csrf = ""
        for part in cookie.split(separator: ";") {
            let kv = part.trimmingCharacters(in: .whitespaces).split(separator: "=", maxSplits: 1)
            if kv.count == 2, kv[0] == "bili_jct" { csrf = String(kv[1]) }
        }
        guard !csrf.isEmpty else { return }
        let visitId = UUID().uuidString.lowercased()
        // 1) Room entry action.
        if let url = URL(string: "https://api.live.bilibili.com/xlive/web-room/v1/index/roomEntryAction") {
            var request = makeRequest(url)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = "room_id=\(roomId)&platform=pc&csrf=\(csrf)&visit_id=\(visitId)".data(using: .utf8)
            _ = try? await URLSession.shared.data(for: request)
        }
        // 2) Watch heartbeat (what actually writes the history record).
        if let url = URL(string: "https://live-trace.bilibili.com/xlive/data-interface/v1/heartbeat/webHeartBeat") {
            let ts = Int(Date().timeIntervalSince1970 * 1000)
            let hb = "[60,\(roomId),1,\(ts)]"
            let encoded = hb.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? hb
            var request = makeRequest(url)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = "hb=\(encoded)&pf=web&csrf=\(csrf)&visit_id=\(visitId)".data(using: .utf8)
            _ = try? await URLSession.shared.data(for: request)
        }
    }

    /// Latest live keyframe (near-real-time frame) for the room.
    func roomKeyframeURL(roomId: Int) async -> URL? {
        guard let dict = try? await getJSON("https://api.live.bilibili.com/room/v1/Room/get_info?room_id=\(roomId)"),
              let data = dict["data"] as? [String: Any] else { return nil }
        for key in ["keyframe", "user_cover", "background"] {
            if let value = data[key] as? String, !value.isEmpty, let url = URL(string: value) {
                return url
            }
        }
        return nil
    }

    // MARK: - User / QR login

    func currentUser() async throws -> BiliUser {
        let dict = try await getJSON("https://api.bilibili.com/x/web-interface/nav",
                                     referer: "https://www.bilibili.com/")
        guard let data = dict["data"] as? [String: Any],
              (data["isLogin"] as? Bool) == true else {
            throw BiliError.notLoggedIn
        }
        return BiliUser(
            mid: intValue(data["mid"]),
            uname: stringValue(data, ["uname"]),
            face: stringValue(data, ["face"])
        )
    }

    enum QRStatus {
        case waiting
        case scanned
        case expired
        case success(cookie: String)
    }

    private var loginSession: URLSession {
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = HTTPCookieStorage.shared
        config.httpShouldSetCookies = true
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config)
    }

    func generateQR() async throws -> (url: String, key: String) {
        // Clear stale bilibili cookies so a fresh login is captured cleanly.
        if let cookies = HTTPCookieStorage.shared.cookies {
            for cookie in cookies where cookie.domain.contains("bilibili") {
                HTTPCookieStorage.shared.deleteCookie(cookie)
            }
        }
        var request = URLRequest(url: URL(string: "https://passport.bilibili.com/x/passport-login/web/qrcode/generate?source=main-fe-header")!)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        let (data, _) = try await loginSession.data(for: request)
        guard let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let payload = dict["data"] as? [String: Any],
              let url = payload["url"] as? String,
              let key = payload["qrcode_key"] as? String else {
            throw BiliError.message("二维码生成失败")
        }
        return (url, key)
    }

    func pollQR(key: String) async throws -> QRStatus {
        var components = URLComponents(string: "https://passport.bilibili.com/x/passport-login/web/qrcode/poll")!
        components.queryItems = [
            URLQueryItem(name: "qrcode_key", value: key),
            URLQueryItem(name: "source", value: "main-fe-header")
        ]
        var request = URLRequest(url: components.url!)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        let (data, _) = try await loginSession.data(for: request)
        guard let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let payload = dict["data"] as? [String: Any] else {
            throw BiliError.message("登录状态查询失败")
        }
        switch intValue(payload["code"]) {
        case 86101:
            return .waiting
        case 86090:
            return .scanned
        case 86038:
            return .expired
        case 0:
            let cookie = try await collectLoginCookies(payload: payload)
            return .success(cookie: cookie)
        default:
            return .waiting
        }
    }

    private func collectLoginCookies(payload: [String: Any]) async throws -> String {
        let wanted = ["SESSDATA", "bili_jct", "DedeUserID", "DedeUserID__ckMd5", "sid"]
        var found: [String: String] = [:]

        func harvest() {
            for cookie in HTTPCookieStorage.shared.cookies ?? [] where cookie.domain.contains("bilibili") {
                if wanted.contains(cookie.name) { found[cookie.name] = cookie.value }
            }
        }
        harvest()

        // Newer flow: data.url is a cross-domain ticket URL that must be
        // visited to receive the real cookies via Set-Cookie. Older flow
        // embedded SESSDATA directly in that URL's query.
        if found["SESSDATA"] == nil, let urlString = payload["url"] as? String,
           let url = URL(string: urlString) {
            if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
               let items = components.queryItems {
                for item in items where wanted.contains(item.name) {
                    if let value = item.value, !value.isEmpty { found[item.name] = value }
                }
            }
            if found["SESSDATA"] == nil {
                var request = URLRequest(url: url)
                request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
                request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
                _ = try? await loginSession.data(for: request)
                harvest()
            }
        }

        guard let sessdata = found["SESSDATA"], !sessdata.isEmpty else {
            throw BiliError.message("扫码成功了，但没拿到登录凭证，请重试")
        }
        return wanted.compactMap { name in
            guard let value = found[name], !value.isEmpty else { return nil }
            return "\(name)=\(value)"
        }.joined(separator: "; ")
    }
}
