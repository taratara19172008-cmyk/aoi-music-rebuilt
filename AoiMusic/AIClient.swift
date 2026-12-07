import Foundation
import Combine
import Security

@MainActor
final class AIClient: ObservableObject {
    static let shared = AIClient()

    enum Provider: String, CaseIterable, Identifiable {
        case deepSeek = "DeepSeek", qwen = "通义千问", zhipu = "智谱", kimi = "Kimi", openAI = "OpenAI", custom = "自定义"
        var id: String { rawValue }
        var displayName: String {
            switch self {
            case .deepSeek: return AoiStrings.value("providerDeepSeek")
            case .qwen: return AoiStrings.value("providerQwen")
            case .zhipu: return AoiStrings.value("providerZhipu")
            case .kimi: return AoiStrings.value("providerKimi")
            case .openAI: return AoiStrings.value("providerOpenAI")
            case .custom: return AoiStrings.value("providerCustom")
            }
        }
        var endpoint: String {
            switch self {
            case .deepSeek: return "https://api.deepseek.com/chat/completions"
            case .qwen: return "https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions"
            case .zhipu: return "https://open.bigmodel.cn/api/paas/v4/chat/completions"
            case .kimi: return "https://api.moonshot.cn/v1/chat/completions"
            case .openAI: return "https://api.openai.com/v1/chat/completions"
            case .custom: return ""
            }
        }
        var defaultModel: String {
            switch self {
            case .deepSeek: return "deepseek-chat"
            case .qwen: return "qwen-plus"
            case .zhipu: return "glm-4-flash"
            case .kimi: return "moonshot-v1-8k"
            case .openAI: return "gpt-4o-mini"
            case .custom: return ""
            }
        }
    }

    @Published var provider: Provider = Provider(rawValue: UserDefaults.standard.string(forKey: "aoi.ai.provider") ?? "DeepSeek") ?? .deepSeek {
        didSet { UserDefaults.standard.set(provider.rawValue, forKey: "aoi.ai.provider") }
    }
    @Published var model = UserDefaults.standard.string(forKey: "aoi.ai.model") ?? "deepseek-chat" {
        didSet { UserDefaults.standard.set(model, forKey: "aoi.ai.model") }
    }
    @Published var customEndpoint = UserDefaults.standard.string(forKey: "aoi.ai.endpoint") ?? "" {
        didSet { UserDefaults.standard.set(customEndpoint, forKey: "aoi.ai.endpoint") }
    }
    @Published private(set) var isGenerating = false
    private init() {}

    func setKey(_ key: String) throws { try AoiKeychain.save(key, account: provider.rawValue) }
    func hasKey() -> Bool { (try? AoiKeychain.read(account: provider.rawValue).isEmpty == false) ?? false }

    func recommendSongs(prompt: String, contextItems: [MusicItem]) async throws -> [MusicItem] {
        let key = try AoiKeychain.read(account: provider.rawValue)
        guard !key.isEmpty else { throw AIError.missingKey }
        let endpointText = provider == .custom ? customEndpoint : provider.endpoint
        guard let endpoint = URL(string: endpointText), endpoint.scheme == "https" else { throw AIError.invalidEndpoint }
        isGenerating = true
        defer { isGenerating = false }
        let profile = Dictionary(grouping: contextItems, by: \.artistName).sorted { $0.value.count > $1.value.count }.prefix(8).map(\.key).joined(separator: ", ")
        let library = contextItems.prefix(12).map { "\($0.title) - \($0.artistName)" }.joined(separator: "\n")
        let system = "你是 AoiMusic 歌曲检索助手。只输出 JSON：{\"songs\":[{\"title\":\"\",\"artist\":\"\"}]}。最多 8 首，必须是真实歌曲，不要输出解释或 Markdown。"
        let user = "用户需求：\(prompt)\n口味画像：\(profile)\n近期歌曲：\n\(library)"
        let body: [String: Any] = ["model": model.isEmpty ? provider.defaultModel : model, "temperature": 0.4, "response_format": ["type": "json_object"], "messages": [["role": "system", "content": system], ["role": "user", "content": user]]]
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw AIError.provider(String(data: data, encoding: .utf8) ?? "服务商请求失败")
        }
        let outer = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let choices = outer?["choices"] as? [[String: Any]]
        guard let message = choices?.first?["message"] as? [String: Any], var content = message["content"] as? String else { throw AIError.invalidResponse }
        content = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if content.hasPrefix("```") {
            content = content.replacingOccurrences(of: #"^```(?:json)?\s*|\s*```$"#, with: "", options: .regularExpression)
        }
        guard let json = try? JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any], let songs = json["songs"] as? [[String: Any]] else { throw AIError.invalidResponse }
        var output: [MusicItem] = []
        for candidate in songs.prefix(8) {
            guard let title = candidate["title"] as? String, let artist = candidate["artist"] as? String else { continue }
            let found = (try? await APIClient.shared.search("\(title) \(artist)", category: .songs, storefront: EngineBridge.shared.storefront, limit: 8)) ?? []
            let match = found.first { $0.title.localizedCaseInsensitiveContains(title) && $0.artistName.localizedCaseInsensitiveContains(artist) } ?? found.first
            if let match, !output.contains(where: { $0.id == match.id }) { output.append(match) }
        }
        return output
    }
}

enum AIError: LocalizedError {
    case missingKey, invalidEndpoint, invalidResponse, provider(String)
    var errorDescription: String? {
        switch self {
        case .missingKey: return "请先配置当前 AI 服务商 API Key"
        case .invalidEndpoint: return "自定义服务地址必须是 HTTPS URL"
        case .invalidResponse: return "AI 没有返回有效歌曲数据"
        case .provider(let value): return value
        }
    }
}

private enum AoiKeychain {
    static func save(_ value: String, account: String) throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.aoimusic.ai", kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
        var insert = query
        insert[kSecValueData as String] = Data(value.utf8)
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(insert as CFDictionary, nil)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
    static func read(account: String) throws -> String {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.aoimusic.ai", kSecAttrAccount as String: account, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data, let text = String(data: data, encoding: .utf8) else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        return text
    }
}
