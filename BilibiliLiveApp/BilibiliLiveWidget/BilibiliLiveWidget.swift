import SwiftUI
import WidgetKit
import ActivityKit
import CoreText

/// Bundled Chinese typewriter (monospace) font for danmaku.
private let danmakuFontRegistered: Bool = {
    guard let url = Bundle.main.url(forResource: "LXGWWenKaiMono-Regular", withExtension: "ttf") else { return false }
    return CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
}()

private let bilibiliBlue = Color(red: 0.133, green: 0.678, blue: 0.894)

struct BilibiliLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LiveActivityAttributes.self) { context in
            Group {
                if context.isStale { Color.clear.frame(height: 1) }
                else { lockScreenView(context: context) }
            }
                .onAppear { _ = danmakuFontRegistered }
                .activityBackgroundTint(bilibiliBlue.opacity(0.85))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    coverView(context: context, width: 56, height: 42)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.state.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(context.state.messages.suffix(3).enumerated()), id: \.offset) { _, line in
                            Text(line.text)
                                .font(.custom("LXGWWenKaiMono-Regular", size: 13))
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Image(systemName: "tv.fill")
                    .foregroundStyle(bilibiliBlue)
            } compactTrailing: {
                Text("LIVE")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.red)
            } minimal: {
                Image(systemName: "tv.fill")
                    .foregroundStyle(bilibiliBlue)
            }
        }
    }

    private func lockScreenView(context: ActivityViewContext<LiveActivityAttributes>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(context.state.title)
                    .font(.custom("LXGWWenKaiMono-Regular", size: 16))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.55)
                Spacer(minLength: 0)
                Image(systemName: context.state.isPlaying ? "speaker.wave.2.fill" : "pause.fill")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.9))
            }
            HStack(spacing: 6) {
                Text("LIVE")
                    .font(.custom("LXGWWenKaiMono-Regular", size: 11))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.red, in: Capsule())
                Text(context.state.uname)
                    .font(.custom("LXGWWenKaiMono-Regular", size: 14))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                if !context.state.onlineText.isEmpty {
                    Text(context.state.onlineText)
                        .font(.custom("LXGWWenKaiMono-Regular", size: 12))
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(context.state.messages.suffix(3).enumerated()), id: \.offset) { _, line in
                    Text(line.text)
                        .font(.custom("LXGWWenKaiMono-Regular", size: 15))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(16)
    }

    @ViewBuilder
    private func avatarView(line: DanmuLine) -> some View {
        if let data = line.avatarJPEG, let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 24, height: 24)
                .clipShape(Circle())
        } else {
            ZStack {
                Circle().fill(.white.opacity(0.25))
                Image(systemName: "person.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .frame(width: 24, height: 24)
        }
    }

    @ViewBuilder
    private func coverView(context: ActivityViewContext<LiveActivityAttributes>, width: CGFloat, height: CGFloat) -> some View {
        if let data = context.state.coverJPEG, let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.white.opacity(0.22))
                Image(systemName: "tv.fill")
                    .font(.system(size: height * 0.42))
                    .foregroundStyle(.white)
            }
            .frame(width: width, height: height)
        }
    }
}

@main
struct BilibiliLiveWidgetBundle: WidgetBundle {
    var body: some Widget {
        BilibiliLiveActivityWidget()
    }
}
