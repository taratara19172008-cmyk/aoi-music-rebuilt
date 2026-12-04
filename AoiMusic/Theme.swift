import SwiftUI
import UIKit
import CoreGraphics

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private let defaults = UserDefaults.standard
    @Published var accentIndex: Int { didSet { defaults.set(accentIndex, forKey: "aoi.accentIndex") } }
    @Published var customAccentHex: String { didSet { defaults.set(customAccentHex, forKey: "aoi.customAccentHex") } }
    @Published var useCustomAccent: Bool { didSet { defaults.set(useCustomAccent, forKey: "aoi.useCustomAccent") } }
    @Published var language: String { didSet { defaults.set(language, forKey: "aoi.language") } }
    @Published var backgroundData: Data? { didSet { defaults.set(backgroundData, forKey: "aoi.backgroundData") } }
    @Published var relayEnabled: Bool { didSet { defaults.set(relayEnabled, forKey: "aoi.relayEnabled") } }
    @Published var showMotionArtwork: Bool { didSet { defaults.set(showMotionArtwork, forKey: "aoi.motionArtwork") } }
    let accentHexes = ["#E53935", "#FF7043", "#F4B400", "#43A047", "#00A6A6", "#4285F4", "#9C5BCE"]

    private init() {
        accentIndex = defaults.object(forKey: "aoi.accentIndex") as? Int ?? 0
        customAccentHex = defaults.string(forKey: "aoi.customAccentHex") ?? "#E53935"
        useCustomAccent = defaults.bool(forKey: "aoi.useCustomAccent")
        language = defaults.string(forKey: "aoi.language") ?? "zh"
        backgroundData = defaults.data(forKey: "aoi.backgroundData")
        relayEnabled = defaults.object(forKey: "aoi.relayEnabled") as? Bool ?? true
        showMotionArtwork = defaults.object(forKey: "aoi.motionArtwork") as? Bool ?? true
    }

    var accentTint: Color {
        Color(hex: useCustomAccent ? customAccentHex : accentHexes[min(max(accentIndex, 0), accentHexes.count - 1)])
    }
}

/// One material entrance for every native glass surface. iOS 26 uses the system
/// Liquid Glass renderer; iOS 17-25 get a translucent material, accent tint,
/// specular edge and a restrained shadow rather than an opaque gray tile.
struct AoiGlassModifier: ViewModifier {
    var radius: CGFloat
    var interactive: Bool
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }
    private var tint: Color { AppSettings.shared.accentTint }

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if interactive {
                content.glassEffect(.regular.tint(tint.opacity(0.22)).interactive(), in: shape)
            } else {
                content.glassEffect(.regular.tint(tint.opacity(0.18)), in: shape)
            }
        } else {
            content
                .background {
                    shape.fill(.ultraThinMaterial)
                        .overlay {
                            shape.fill(
                                LinearGradient(
                                    colors: [tint.opacity(0.16), .white.opacity(0.07), tint.opacity(0.05)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        }
                        .overlay {
                            shape.stroke(
                                LinearGradient(colors: [.white.opacity(0.72), tint.opacity(0.24), .white.opacity(0.12)], startPoint: .topLeading, endPoint: .bottomTrailing),
                                lineWidth: 1
                            )
                        }
                        .shadow(color: tint.opacity(0.08), radius: 14, x: 0, y: 7)
                }
                .clipShape(shape)
        }
    }
}

extension View {
    func aoiGlass(radius: CGFloat = 24, interactive: Bool = true) -> some View {
        modifier(AoiGlassModifier(radius: radius, interactive: interactive))
    }
}

/// Shared app backdrop. A selected photograph remains visible under a tinted
/// translucent veil; the default canvas follows the active accent color.
struct AoiBackgroundView: View {
    var imageData: Data?
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if let imageData, let image = UIImage(data: imageData) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                    Rectangle().fill(.ultraThinMaterial).opacity(0.62)
                    LinearGradient(
                        colors: [settings.accentTint.opacity(0.20), .clear, settings.accentTint.opacity(0.14)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Rectangle().fill(.white.opacity(0.035))
                } else {
                    LinearGradient(
                        colors: [
                            settings.accentTint.opacity(0.19),
                            Color(uiColor: .systemBackground),
                            settings.accentTint.opacity(0.075),
                            Color(uiColor: .secondarySystemBackground)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Circle()
                        .fill(settings.accentTint.opacity(0.13))
                        .frame(width: proxy.size.width * 0.9)
                        .blur(radius: 80)
                        .offset(x: proxy.size.width * 0.40, y: -proxy.size.height * 0.30)
                    Circle()
                        .fill(.white.opacity(0.24))
                        .frame(width: proxy.size.width * 0.72)
                        .blur(radius: 90)
                        .offset(x: -proxy.size.width * 0.48, y: proxy.size.height * 0.36)
                    Rectangle().fill(.ultraThinMaterial).opacity(0.10)
                }
            }
            .overlay(alignment: .top) {
                LinearGradient(colors: [.white.opacity(0.20), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 150)
                    .allowsHitTesting(false)
            }
            .ignoresSafeArea()
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

extension Color {
    init(hex: String) {
        let valueString = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: valueString).scanHexInt64(&value)
        let r = Double((value >> 16) & 0xff) / 255
        let g = Double((value >> 8) & 0xff) / 255
        let b = Double(value & 0xff) / 255
        self.init(red: r, green: g, blue: b)
    }
}

enum AoiStrings {
    static let dictionary: [String: [String: String]] = [
        "zh": [
            "home":"首页","search":"搜索","radio":"电台","library":"资料库","settings":"设置","all":"全部","artists":"艺人","songs":"歌曲","albums":"专辑","playlists":"歌单","playlist":"歌单","favorites":"喜爱","nowPlaying":"正在播放","recent":"最近播放","recommended":"为你推荐","login":"连接 Apple Music","logout":"退出登录","empty":"这里还没有内容","play":"播放","pause":"暂停","queue":"播放队列","lyrics":"歌词","ai":"AI 推荐","favoritesEmptyTitle":"还没有喜爱的内容","favoritesEmptyMessage":"在歌曲、专辑或艺人页面点按心形即可收藏","playPopular":"播放热门歌曲","topSongs":"热门歌曲","searchPlaceholder":"搜索歌曲、专辑、艺人和歌单","recentSearches":"最近搜索的内容","startSearch":"开始搜索","searchHint":"搜索歌曲、专辑、艺人或歌单","searching":"正在搜索…","searchFailed":"搜索失败","share":"分享","noPlaying":"还没有正在播放的歌曲","noPlayingDetail":"从首页或资料库选择一首歌曲","noLyrics":"暂无歌词","lyricsUnavailable":"暂时无法获取歌词","done":"完成","album":"专辑","addedFavorite":"已收藏","addFavorite":"收藏专辑","delete":"删除","account":"Apple Music 账号","authorizationStatus":"授权状态","connected":"已连接","notConnected":"未连接","appearance":"外观","accent":"强调色","customAccent":"自定义强调色 HEX","applyAccent":"应用自定义颜色","zhLanguage":"简体中文","chooseBackground":"选择并裁剪全屏背景图","clearBackground":"清除背景图","engine":"播放引擎","engineVersion":"引擎版本","relay":"Apple Music 请求 Relay 中转","motion":"App 内动态封面","viewLogs":"查看运行日志（最多 80 条）","healthCheck":"检查引擎状态","aiService":"AI 服务","provider":"服务商","model":"模型名称","apiKey":"当前服务商 API Key","saveKey":"安全保存到 Keychain","keySaved":"已保存到本机 Keychain","diagnostics":"诊断","musicKitAuth":"MusicKit 授权","engineReady":"引擎就绪","logTitle":"运行日志","cropInstruction":"拖动图片调整位置，缩放滑块调整取景范围。","zoom":"缩放","imageUnavailable":"无法读取图片","cropTitle":"裁剪背景图","cancel":"取消","save":"保存","aiConsultant":"AI 音乐顾问","aiDescription":"描述想听的氛围、风格或场景，结果只显示可播放歌曲卡片","whatToHear":"想听什么？","aiRecommendations":"AI 音乐推荐","noPlayable":"没有匹配到可播放的歌曲","noSongs":"没有歌曲","listUnavailable":"无法读取此列表的歌曲","deletePlaylist":"删除歌单","noPlaylists":"还没有歌单","noLibrarySongs":"资料库里还没有歌曲","noFavoriteArtists":"还没有收藏艺人","createPlaylist":"新建歌单","playlistName":"歌单名称","create":"创建","appleRadio":"Apple Music 电台","noStations":"暂无电台","noStationsHint":"暂时没有可显示的电台","welcome":"欢迎回来","slogan":"让音乐接管此刻","yourLibrary":"你的资料库","playNow":"立即播放","removeFavorite":"取消喜爱","addToPlaylist":"添加到歌单","addToFavorites":"添加到喜爱","similarStyle":"推荐和这张作品风格相近的歌曲","libraryTitle":"资料库","libraryPlaylistEmpty":"还没有歌单","librarySongsEmpty":"资料库里还没有歌曲","libraryArtistsEmpty":"还没有收藏艺人","language":"语言","airplay":"AirPlay","volume":"音量","providerCustom":"自定义","providerQwen":"通义千问","providerZhipu":"智谱 AI","providerDeepSeek":"DeepSeek","providerKimi":"Kimi","providerOpenAI":"OpenAI","searchPrompt":"正在搜索…","radioTitle":"电台","customEndpoint":"HTTPS API Endpoint","storefront":"Storefront","authorized":"已授权","notAuthorized":"未授权","readyStatus":"就绪","notReadyStatus":"未就绪",
            "stageWaitingScript":"等待 MusicKit 脚本","stageConfiguring":"正在配置 MusicKit","stageWaitingInstance":"正在创建 MusicKit 实例","stageInstallingEvents":"正在安装播放事件","stageRetrying":"初始化失败，准备重试","stageFailed":"初始化失败","stageReady":"引擎已就绪","radioAuthHint":"请先连接 Apple Music 账号，再重新加载电台。","radioUnavailable":"电台暂时无法加载，请稍后重试或检查 Apple Music 服务配置。","radioConfigError":"Apple Music 服务授权失败，请检查应用 Developer Token 配置。","retry":"重试","connectAccount":"连接 Apple Music 账号","engineStage":"初始化阶段","engineDetail":"初始化详情","engineRetry":"重新初始化引擎","engineNotStarted":"尚未启动","engineUnknown":"状态未知","favoriteHint":"收藏内容会从 Apple Music 资料库同步"
        ],
        "en": [
            "home":"Home","search":"Search","radio":"Radio","library":"Library","settings":"Settings","all":"All","artists":"Artists","songs":"Songs","albums":"Albums","playlists":"Playlists","playlist":"Playlist","favorites":"Favorites","nowPlaying":"Now Playing","recent":"Recently Played","recommended":"Made for You","login":"Connect Apple Music","logout":"Sign Out","empty":"Nothing here yet","play":"Play","pause":"Pause","queue":"Up Next","lyrics":"Lyrics","ai":"AI Recommendations","favoritesEmptyTitle":"No Favorites Yet","favoritesEmptyMessage":"Tap the heart to save","playPopular":"Play Top Songs","topSongs":"Top Songs","searchPlaceholder":"Search songs, albums, artists, playlists","recentSearches":"Recent Searches","startSearch":"Start Searching","searchHint":"Search Apple Music","searching":"Searching…","searchFailed":"Search Failed","share":"Share","noPlaying":"Nothing Is Playing","noPlayingDetail":"Choose a song from Home or Library","noLyrics":"No Lyrics","lyricsUnavailable":"Lyrics unavailable","done":"Done","album":"Album","addedFavorite":"Saved","addFavorite":"Add to Favorites","delete":"Delete","account":"Apple Music Account","authorizationStatus":"Authorization","connected":"Connected","notConnected":"Not Connected","appearance":"Appearance","accent":"Accent Color","customAccent":"Custom Accent HEX","applyAccent":"Apply Color","zhLanguage":"Simplified Chinese","chooseBackground":"Choose and Crop Background","clearBackground":"Clear Background","engine":"Playback Engine","engineVersion":"Engine Version","relay":"Relay Apple Music Requests","motion":"In-App Motion Artwork","viewLogs":"View Logs (up to 80)","healthCheck":"Check Engine Health","aiService":"AI Service","provider":"Provider","model":"Model","apiKey":"API Key","saveKey":"Save to Keychain","keySaved":"Saved to Keychain","diagnostics":"Diagnostics","musicKitAuth":"MusicKit Authorization","engineReady":"Engine Ready","logTitle":"Runtime Logs","cropInstruction":"Drag to reposition and zoom to crop.","zoom":"Zoom","imageUnavailable":"Unable to Read Image","cropTitle":"Crop Background","cancel":"Cancel","save":"Save","aiConsultant":"AI Music Guide","aiDescription":"Describe a mood or style. Results are playable song cards only.","whatToHear":"What would you like to hear?","aiRecommendations":"AI Music Picks","noPlayable":"No playable matches","noSongs":"No Songs","listUnavailable":"Could not load this list","deletePlaylist":"Delete Playlist","noPlaylists":"No Playlists","noLibrarySongs":"No library songs","noFavoriteArtists":"No Favorite Artists","createPlaylist":"New Playlist","playlistName":"Playlist Name","create":"Create","appleRadio":"Apple Music Radio","noStations":"No Stations","noStationsHint":"No stations available","welcome":"Welcome Back","slogan":"Let Music Take Over This Moment","yourLibrary":"Your Library","playNow":"Play Now","removeFavorite":"Remove Favorite","addToPlaylist":"Add to Playlist","addToFavorites":"Add to Favorites","similarStyle":"Recommend similar songs","libraryTitle":"Library","libraryPlaylistEmpty":"No playlists","librarySongsEmpty":"No library songs","libraryArtistsEmpty":"No favorite artists","language":"Language","airplay":"AirPlay","volume":"Volume","providerCustom":"Custom","providerQwen":"Tongyi Qianwen","providerZhipu":"Zhipu AI","providerDeepSeek":"DeepSeek","providerKimi":"Kimi","providerOpenAI":"OpenAI","searchPrompt":"Searching…","radioTitle":"Radio","customEndpoint":"HTTPS API Endpoint","storefront":"Storefront","authorized":"Authorized","notAuthorized":"Not Authorized","readyStatus":"Ready","notReadyStatus":"Not Ready",
            "stageWaitingScript":"Waiting for MusicKit script","stageConfiguring":"Configuring MusicKit","stageWaitingInstance":"Creating MusicKit instance","stageInstallingEvents":"Installing playback events","stageRetrying":"Initialization failed; retrying","stageFailed":"Initialization failed","stageReady":"Engine ready","radioAuthHint":"Connect your Apple Music account, then reload Radio.","radioUnavailable":"Radio is temporarily unavailable. Retry later or check the Apple Music service configuration.","radioConfigError":"Apple Music catalog authorization failed. Check the app Developer Token configuration.","retry":"Retry","connectAccount":"Connect Apple Music","engineStage":"Initialization stage","engineDetail":"Initialization detail","engineRetry":"Retry engine initialization","engineNotStarted":"Not started","engineUnknown":"Unknown","favoriteHint":"Favorites sync with your Apple Music library"
        ]
    ]

    static func value(_ key: String) -> String {
        let language = UserDefaults.standard.string(forKey: "aoi.language") ?? "zh"
        return dictionary[language]?[key] ?? dictionary["zh"]?[key] ?? key
    }

    static func engineStage(_ raw: String) -> String {
        let key: String
        switch raw {
        case "waitingForScript": key = "stageWaitingScript"
        case "configuring": key = "stageConfiguring"
        case "waitingForInstance": key = "stageWaitingInstance"
        case "installingEvents": key = "stageInstallingEvents"
        case "retryScheduled": key = "stageRetrying"
        case "failed": key = "stageFailed"
        case "ready": key = "stageReady"
        case "idle": key = "engineNotStarted"
        default: key = "engineUnknown"
        }
        return value(key)
    }
}

enum ArtworkColorSampler {
    static func sample(_ image: UIImage) -> UIColor? {
        guard let cg = image.cgImage else { return nil }
        var bytes = [UInt8](repeating: 0, count: 4)
        // Explicit RGBA byte order: R, G, B, A. Do not replace this with the
        // platform default; doing so swaps red and blue on some devices.
        let info = CGBitmapInfo.byteOrder32Big.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue))
        let space = CGColorSpaceCreateDeviceRGB()
        bytes.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space, bitmapInfo: info.rawValue) else { return }
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        let alpha = max(CGFloat(bytes[3]) / 255, 0.001)
        return UIColor(red: min(1, CGFloat(bytes[0]) / 255 / alpha), green: min(1, CGFloat(bytes[1]) / 255 / alpha), blue: min(1, CGFloat(bytes[2]) / 255 / alpha), alpha: 1)
    }
}
