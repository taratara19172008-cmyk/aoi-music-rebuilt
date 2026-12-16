# AoiMusic Native Rewrite

Fresh SwiftUI + hidden WKWebView + MusicKit JS v3 implementation. Deployment target: iOS 17.0 for both the app and WidgetKit extension. The JS engine is version 109.21.

## Open / build

Open `AoiMusic.xcodeproj` in Xcode or submit the directory to Codemagic using `codemagic.yaml` and workflow `ios-development`.

The current environment did not have Xcode or an iOS SDK, so this package has passed static parsing and configuration checks only. It has not yet produced a signed IPA or been installed on a device.

## Private configuration

Create a private Codemagic environment group named `aoimusic` with:

- `AOI_DEVELOPER_TOKEN`: your existing Apple Music Developer Token. The supplied specification says its expiry is 2027-01-14; verify the actual token in your Apple Developer account.
- `AOI_RELAY_BASE`: your deployed Vercel relay base URL.
- `AOI_ENGINE_UPDATE_URL`: a raw.githubusercontent.com URL that returns the current `engine.html`.

The workflow injects these values into the app's real `Info.plist` during the build. No developer token has been fabricated or committed.

### Relay endpoint contract

The client relay adapter currently sends eligible absolute Apple Music URLs as `/?url=<percent-encoded-absolute-url>`. The Vercel server must enforce the `*.music.apple.com` allowlist and rewrite Origin/Referer on the server. `js-cdn.music.apple.com` is never rewritten. If your deployed relay uses a different path/query contract, update `rewriteURL()` in `AoiMusic/engine.html` to its actual contract before release.

## Signing

Default identifiers in the Xcode project are:

- `com.aoimusic.native`
- `com.aoimusic.native.widget`

Change them if your Apple Developer App IDs differ. The App and Widget provisioning profiles must both contain the fixed App Group `group.c2bb27f0fc08e2b5.1`. Add the relevant signing certificate and provisioning profiles in Codemagic. The workflow is configured for a development IPA; signing asset selection must be verified in Codemagic.

## Architecture constraints preserved

- SwiftUI native UI + hidden WKWebView + MusicKit JS v3.
- Engine owns queue mutations, playLater completion and preview recovery; Swift is observer/controller only.
- `setQueue` is ID-only. No `changeToMediaAtIndex` or resource/data queue creation.
- One `op` chain and one `mutate` queue lock; slow queue calls are observed, not replayed.
- Preview repair runs once per track per actual foreground epoch and fails closed after one rebuild.
- App Lock Screen artwork is static; motion HLS artwork is App-only.
- No Shazam, Shazam widget, downloads or DOM dialog presentation.


---

## 📖 项目介绍（中文）

> **项目定位：App 版 Apple Music 播放器（GPT 重写版）**（`aoi-music-rebuilt`）。本仓库是 iOS App 版，不是网页版，也不是 BiliLive 的独立仓库。

`aoi-music-rebuilt` 是 AoiMusic 的 App 版重写实现：SwiftUI 原生界面 + 隐藏的 WKWebView + MusicKit JS v3，部署目标 iOS 17.0（App 与 Widget 扩展），JS 引擎版本 109.21（见上方英文技术说明）。用 Xcode 打开 `AoiMusic.xcodeproj`，或把本目录提交到 Codemagic、用根目录 `codemagic.yaml` 的 `ios-development` workflow 构建。私有配置（开发者令牌、relay 地址、engine 更新地址）通过 Codemagic 环境组 `aoimusic` 在构建时注入 `Info.plist`，仓库里不提交任何开发者令牌。

### 三个项目如何分开

| 项目 | 仓库 | 说明 |
| --- | --- | --- |
| 网页版 Apple Music 播放器 | [aoi-music](https://github.com/taratara19172008-cmyk/aoi-music) | 网页版，在线使用：<https://taratara19172008-cmyk.github.io/aoi-music/> |
| App 版 Apple Music 播放器 | [aoi-music-rebuilt](https://github.com/taratara19172008-cmyk/aoi-music-rebuilt)（本仓库） | App 版（GPT 重写版） |
| App 版旧版存档 | [aoi-music-native](https://github.com/taratara19172008-cmyk/aoi-music-native) | App 版旧版存档，不再作为当前版本 |
| BiliLive 只听直播 App | [bililive](https://github.com/taratara19172008-cmyk/bililive) | 只听 Bilibili 直播的 iOS App |

### 关于 BilibiliLiveApp 文件夹（不要删 / 不要移）

本仓库根目录的 `codemagic.yaml` 同时包含 AoiMusic 与 BiliLive 两个 workflow，BiliLive 的可构建代码目前仍在本仓库的 `BilibiliLiveApp/` 文件夹里，并通过 Codemagic 在这里构建。BiliLive 已另建独立仓库 [bililive](https://github.com/taratara19172008-cmyk/bililive) 作为项目入口与说明，但在构建迁移完成并验证之前，**不要删除或移动 `BilibiliLiveApp/`**，否则现有 Codemagic 构建会中断。

## ⬇️ 下载链接

- **最新版本：AoiMusic v131**
- **下载页（GitHub Releases）：<https://github.com/taratara19172008-cmyk/aoi-music-rebuilt/releases>** —— 在该页下载对应版本的 IPA 安装包。
- IPA 通过 Codemagic 构建（本仓库根目录 `codemagic.yaml` 的 `ios-development` workflow）；构建产物发布到上面的 Releases 页后即可下载。
- 源码仓库：<https://github.com/taratara19172008-cmyk/aoi-music-rebuilt>
- 只想在浏览器里听、不装 App：用网页版 <https://taratara19172008-cmyk.github.io/aoi-music/>（仓库 [aoi-music](https://github.com/taratara19172008-cmyk/aoi-music)）。
