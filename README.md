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
