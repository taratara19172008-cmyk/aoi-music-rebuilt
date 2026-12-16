import Foundation
import Compression

/// Bilibili live danmaku over WebSocket. Emits formatted lines for danmaku,
/// gifts, super chats and guard purchases.
@MainActor
final class DanmakuClient {
    struct Event {
        let text: String
        let faceURL: URL?
    }

    var onMessage: ((Event) -> Void)?
    var onWatchedCount: ((Int) -> Void)?
    var onStatus: ((String) -> Void)?

    private var task: URLSessionWebSocketTask?
    private var heartbeatTimer: Timer?
    private var lastReceive = Date()
    private var roomId: Int = 0
    private var uid: Int = 0
    private var generation = 0
    private var reconnectTask: Task<Void, Never>?

    func start(roomId: Int, uid: Int) {
        stop()
        self.roomId = roomId
        self.uid = uid
        generation += 1
        let gen = generation
        Task { await connect(generation: gen) }
    }

    func stop() {
        generation += 1
        reconnectTask?.cancel()
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
    }

    private func connect(generation gen: Int) async {
        do {
            let info = try await BilibiliAPI.shared.danmuInfo(roomId: roomId)
            guard gen == generation else { return }
            var request = URLRequest(url: info.url)
            request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Safari/605.1.15",
                             forHTTPHeaderField: "User-Agent")
            request.setValue("https://live.bilibili.com/", forHTTPHeaderField: "Referer")
            let socket = URLSession.shared.webSocketTask(with: request)
            task = socket
            socket.resume()
            sendAuth(token: info.token)
            startHeartbeat(generation: gen)
            receiveLoop(socket: socket, generation: gen)
        } catch {
            onStatus?("弹幕连接失败：\(error.localizedDescription)")
            scheduleReconnect(generation: gen)
        }
    }

    private func scheduleReconnect(generation gen: Int) {
        guard gen == generation else { return }
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let self, gen == self.generation, !Task.isCancelled else { return }
            await self.connect(generation: gen)
        }
    }

    // MARK: - Packet framing

    private func packet(operation: UInt32, body: Data) -> Data {
        var data = Data()
        let total = UInt32(16 + body.count)
        data.append(contentsOf: withUnsafeBytes(of: total.bigEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: UInt16(16).bigEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: UInt16(1).bigEndian) { Array($0) }) // protover
        data.append(contentsOf: withUnsafeBytes(of: operation.bigEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: UInt32(1).bigEndian) { Array($0) })
        data.append(body)
        return data
    }

    private func sendAuth(token: String) {
        let payload: [String: Any] = [
            "uid": uid,
            "roomid": roomId,
            "protover": 0,
            "platform": "web",
            "type": 2,
            "key": token,
            "buvid": BilibiliAPI.shared.buvid3
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return }
        task?.send(.data(packet(operation: 7, body: body))) { _ in }
    }

    private func startHeartbeat(generation gen: Int) {
        heartbeatTimer?.invalidate()
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, gen == self.generation else { return }
                // Watchdog: silent socket = dead socket, reconnect so
                // danmaku keeps rotating instead of freezing.
                if Date().timeIntervalSince(self.lastReceive) > 50 {
                    self.lastReceive = Date()
                    self.task?.cancel(with: .goingAway, reason: nil)
                    self.scheduleReconnect(generation: gen)
                    return
                }
                self.task?.send(.data(self.packet(operation: 2, body: Data()))) { _ in }
            }
        }
    }

    private func receiveLoop(socket: URLSessionWebSocketTask, generation gen: Int) {
        socket.receive { [weak self] result in
            Task { @MainActor in
                guard let self, gen == self.generation else { return }
                switch result {
                case .success(.data(let data)):
                    self.lastReceive = Date()
                    self.handlePackets(data)
                    self.receiveLoop(socket: socket, generation: gen)
                case .success:
                    self.receiveLoop(socket: socket, generation: gen)
                case .failure(let error):
                    self.onStatus?("弹幕断开：\(error.localizedDescription)")
                    self.scheduleReconnect(generation: gen)
                }
            }
        }
    }

    private func handlePackets(_ data: Data) {
        var offset = 0
        let bytes = [UInt8](data)
        while offset + 16 <= bytes.count {
            let total = Int(UInt32(bytes[offset]) << 24 | UInt32(bytes[offset + 1]) << 16
                            | UInt32(bytes[offset + 2]) << 8 | UInt32(bytes[offset + 3]))
            let headerLen = Int(UInt16(bytes[offset + 4]) << 8 | UInt16(bytes[offset + 5]))
            let protover = Int(UInt16(bytes[offset + 6]) << 8 | UInt16(bytes[offset + 7]))
            let operation = UInt32(bytes[offset + 8]) << 24 | UInt32(bytes[offset + 9]) << 16
                | UInt32(bytes[offset + 10]) << 8 | UInt32(bytes[offset + 11])
            guard total >= headerLen, offset + total <= bytes.count else { break }
            let body = Data(bytes[(offset + headerLen)..<(offset + total)])
            offset += total

            switch operation {
            case 5: // message
                if protover == 2 {
                    if let inflated = zlibDecompress(body) {
                        handlePackets(inflated)
                    }
                } else {
                    handleMessageJSON(body)
                }
            case 8: // auth reply
                onStatus?("弹幕已连接，等待弹幕…")
            case 3: // popularity
                if body.count >= 4 {
                    let value = Int(UInt32(body[0]) << 24 | UInt32(body[1]) << 16
                                    | UInt32(body[2]) << 8 | UInt32(body[3]))
                    if value > 0 { onWatchedCount?(value) }
                }
            default:
                break
            }
        }
    }

    private func zlibDecompress(_ data: Data) -> Data? {
        // Apple Compression's zlib is raw deflate; skip the 2-byte zlib header.
        let payload = data.count > 2 ? data.dropFirst(2) : data
        var capacity = max(payload.count * 8, 65536)
        for _ in 0..<5 {
            var destination = Data(count: capacity)
            let written = destination.withUnsafeMutableBytes { dst -> Int in
                payload.withUnsafeBytes { src -> Int in
                    guard let dstBase = dst.baseAddress, let srcBase = src.baseAddress else { return 0 }
                    return compression_decode_buffer(
                        dstBase.assumingMemoryBound(to: UInt8.self), capacity,
                        srcBase.assumingMemoryBound(to: UInt8.self), payload.count,
                        nil, COMPRESSION_ZLIB)
                }
            }
            if written > 0, written < capacity {
                destination.count = written
                return destination
            }
            if written == capacity {
                capacity *= 4
                continue
            }
            return nil
        }
        return nil
    }

    // MARK: - Message formatting

    private func handleMessageJSON(_ body: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: body),
              let dict = object as? [String: Any],
              let cmd = dict["cmd"] as? String else { return }

        if cmd.hasPrefix("DANMU_MSG") {
            guard let info = dict["info"] as? [Any], info.count > 2,
                  let text = info[1] as? String,
                  let user = info[2] as? [Any], user.count > 1,
                  let uname = user[1] as? String else { return }
            var face: String?
            if let meta = info[0] as? [Any], meta.count > 15,
               let extra = meta[15] as? [String: Any],
               let extraUser = extra["user"] as? [String: Any],
               let base = extraUser["base"] as? [String: Any] {
                face = base["face"] as? String
            }
            onMessage?(Event(text: "\(uname)：\(text)", faceURL: face.flatMap { URL(string: $0) }))
            return
        }

        guard let data = dict["data"] as? [String: Any] else { return }
        switch cmd {
        case "SEND_GIFT":
            let uname = data["uname"] as? String ?? ""
            let gift = data["giftName"] as? String ?? "礼物"
            let num = (data["num"] as? NSNumber)?.intValue ?? 1
            let action = data["action"] as? String ?? "送出"
            if !uname.isEmpty {
                let face = data["face"] as? String
                onMessage?(Event(text: "🎁 \(uname) \(action) \(gift) ×\(num)",
                                 faceURL: face.flatMap { URL(string: $0) }))
            }
        case "SUPER_CHAT_MESSAGE":
            let userInfo = data["user_info"] as? [String: Any]
            let uname = userInfo?["uname"] as? String ?? ""
            let message = data["message"] as? String ?? ""
            if !message.isEmpty {
                let face = userInfo?["face"] as? String
                onMessage?(Event(text: "💬 \(uname)：\(message)",
                                 faceURL: face.flatMap { URL(string: $0) }))
            }
        case "GUARD_BUY":
            let uname = data["username"] as? String ?? ""
            let gift = data["gift_name"] as? String ?? "大航海"
            let num = (data["num"] as? NSNumber)?.intValue ?? 1
            if !uname.isEmpty {
                let face = data["face"] as? String
                onMessage?(Event(text: "⚓ \(uname) 开通了 \(gift) ×\(num)",
                                 faceURL: face.flatMap { URL(string: $0) }))
            }
        case "WATCHED_CHANGE":
            if let num = (data["num"] as? NSNumber)?.intValue, num > 0 {
                onWatchedCount?(num)
            }
        default:
            break
        }
    }
}
