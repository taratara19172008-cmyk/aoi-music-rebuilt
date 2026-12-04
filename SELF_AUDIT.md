# AoiMusic 重写工程自查报告

## 交付内容

本目录是一份重新设计的 SwiftUI + 隐藏 WKWebView + MusicKit JS v3 工程，包含主 App、Widget Extension、资源、实体 Info.plist、entitlements、Xcode project/scheme 和 Codemagic workflow。工程依据用户提供的 v120 / MusicKit JS 109.21 功能规格重新实现，不包含旧项目源码。

## 文件清单

### 主 App：`AoiMusic/`

- `AoiMusicApp.swift`：WindowGroup、音频会话、UIHostingController.safeAreaRegions 运行时 selector / perform / KVC 探测。
- `RootView.swift`：五页侧栏、页面宿主、mini player、搜索框 overlay、全屏播放页、隐藏引擎宿主。
- `EngineBridge.swift`：WKWebView、引擎 HTML 注入、online engine update、generation 防旧消息、JS 消息/命令、健康检查、80 行日志、弹窗 UserScript。
- `Player.swift`：播放状态、队列、授权、实体搜索历史、收藏乐观更新与 tombstone、收藏远端操作串行化、Now Playing 和 Widget 同步。
- `APIClient.swift`：Apple Music Catalog / Library API、分页、ratings、歌单写操作、歌词/TTML、单条 motion artwork，DELETE/PATCH 改写到 amp-api。
- `AIClient.swift`：DeepSeek、通义、智谱、Kimi、OpenAI、自定义服务；Keychain 密钥；解析 AI JSON 后回目录匹配可播放歌曲。
- `Models.swift`：MusicItem、API DTO、资料库项目、Lyrics、搜索历史、AI 卡片和引擎消息模型。
- `Theme.swift`：AppSettings、主题色、语言纯字符串词典、玻璃封装、RGBA 位图取色。
- `WidgetShared.swift`：App Group 快照和 Widget 命令共享。
- `Downloads.swift`：系统分享导出，仅分享，不含下载。
- `engine.html`：MusicKit JS v3、Relay、队列管理、试听治理、网页授权、状态诊断及引擎导出接口。
- `Info.plist` / `AoiMusic.entitlements`：主 App bundle 配置和 App Group 权限。
- `Assets.xcassets`：红色黑胶 App 图标及 AccentColor。

### 页面：`Views/`

`HomeView.swift`、`SearchView.swift`、`SearchFieldView.swift`、`RadioView.swift`、`LibraryView.swift`、`CollectionView.swift`、`ArtistView.swift`、`NowPlayingView.swift`、`FavoritesView.swift`、`AIChatView.swift`、`SettingsView.swift`、`Components.swift`。

### Widget：`AoiWidget/`

`AoiWidget.swift`、`PlaybackIntents.swift`、`Info.plist`、`AoiWidget.entitlements`。播放意图源文件同时加入 App 与 Widget target；`AudioPlaybackIntent` 由系统在主 App 进程执行，符合 Apple 对音频播放意图的要求。

### 工程构建

`AoiMusic.xcodeproj/project.pbxproj`、共享 scheme `AoiMusic.xcscheme`、`codemagic.yaml`。

## 关键跨文件接口

### Swift -> JavaScript

Bridge 导出并调用：`authorize`、`unauthorize`、`authState`、`recoverAuth`、`playQueue`、`playStation`、`play`、`pause`、`next`、`prev`、`seek`、`jumpTo`、`setRepeat`、`setShuffle`、`foreground`、`healthCheck`、`setRelayEnabled`。

`playQueue` 发送 IDs、startIndex、shuffle 和兼容 target ID 参数；引擎不采用 data/resource setQueue。

### JavaScript -> Swift

消息类型包括：`auth`、`boot`、`error`、`item`、`log`、`progress`、`ready`、`state`、`pong`、`previewHealed`、`foreground`、`domdialog`、`jsdialog`。消息带本次 WKWebView generation，旧 generation 消息会被丢弃。兼容收到 `previewExhausted` 时只记录，不采取恢复行为；引擎不会发送该消息。

### 播放规则

- `setQueue` 仅使用 MusicKit JS ID 形式；没有 `changeToMediaAtIndex`。
- `op` 操作串行链与 `mutate` 队列互斥链分离。
- `setQueue` pending 20 秒只打印诊断，不取消、不重发，也不提前释放变更锁。
- Radio setQueue 15 秒超时后抑制额外 `play()`。
- 试听识别在引擎内进行；一首歌每个前台 epoch 最多一次重建；成功要求可信全长；不满足要求时暂停 fail-closed。
- 前台 epoch 只在真实 document hidden -> visible 边沿递增。
- Swift 只观察试听样状态，不切换 storefront，不换歌重播。
- App Repeat 0/1/2 与 MusicKit 0/1/2 映射采用显式转换。

## 自动静态检查

本次打包前执行：

- `swiftc -frontend -parse AoiMusic/*.swift Views/*.swift AoiWidget/*.swift`：通过。
- 从 `engine.html` 提取 inline script 后使用 `node --check`：通过。
- `ENGINE_VERSION` 标记检查：109.21。
- 引擎禁止调用 `changeToMediaAtIndex` 检查：通过。
- 引擎主动发送 `previewExhausted` 检查：未发现。
- 两份 Info.plist、两份 entitlements 的 plist 解码：通过。
- Assets.xcassets JSON：通过。
- `project.pbxproj` 的 `plutil -lint`：通过。
- `codemagic.yaml` YAML 解析：通过。
- App / Widget target source membership 和 iOS 17.0 deployment target：静态核对。

## 当前不能声称已验证的内容

当前执行环境没有 macOS、Xcode、iOS SDK 或 `xcodebuild`，因此没有完成 Apple SDK 类型检查、Xcode 真编译、代码签名、IPA 导出、设备安装或 iPhone 真机测试。Swift parser 通过不等于 Xcode type-check 通过。

以下内容必须进入 Codemagic / 真机验收：

1. MusicKit JS v3 `configure` ready 事件、`playLater` MediaItem 及站点 setQueue 行为。
2. 真实 CN 账户授权和全曲 FairPlay 播放；Relay 路由与 Vercel 服务端规则。
3. Apple Ratings、资料库写入、歌词 TTML、多通道 fallback 和 editorialVideo HLS 响应。
4. AudioPlaybackIntent 运行、App Group、Widget 签名和原生播放控制。
5. 键盘聚焦跳位、侧栏跟手动画、跑马灯以及 Now Playing 下拉转场。

## 仍需用户提供的私有配置

当前会话没有可读的 Developer Token 正文、Vercel Relay URL、GitHub Raw engine URL、Apple Team ID 和可用 provisioning profiles。工程没有伪造这些值，Codemagic workflow 从私有环境变量读取：`AOI_DEVELOPER_TOKEN`、`AOI_RELAY_BASE`、`AOI_ENGINE_UPDATE_URL`。Token 由用户放入私有环境组，不写进仓库。

工程默认 bundle identifier 为 `com.aoimusic.native` 与 `com.aoimusic.native.widget`，应与 Apple Developer / Codemagic provisioning profile 的实际 App IDs 保持一致。App 与 Widget profile 均必须包含 `group.c2bb27f0fc08e2b5.1`。
