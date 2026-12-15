import SwiftUI
import WidgetKit
import ActivityKit

private let bilibiliBlue = Color(red: 0.133, green: 0.678, blue: 0.894)

struct BilibiliLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LiveActivityAttributes.self) { context in
            lockScreenView(context: context)
                .activityBackgroundTint(bilibiliBlue.opacity(0.82))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    coverView(context: context, size: 44)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.state.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(context.state.messages.suffix(3).enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.caption)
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
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                coverView(context: context, size: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(context.state.title)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text("LIVE")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.red, in: Capsule())
                        Text(context.state.uname)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(1)
                        if !context.state.onlineText.isEmpty {
                            Text(context.state.onlineText)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.7))
                                .lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: context.state.isPlaying ? "speaker.wave.2.fill" : "pause.fill")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.9))
            }

            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(context.state.messages.suffix(3).enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.subheadline)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(16)
    }

    @ViewBuilder
    private func coverView(context: ActivityViewContext<LiveActivityAttributes>, size: CGFloat) -> some View {
        if let data = context.state.coverJPEG, let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.white.opacity(0.22))
                Image(systemName: "tv.fill")
                    .font(.system(size: size * 0.42))
                    .foregroundStyle(.white)
            }
            .frame(width: size, height: size)
        }
    }
}

@main
struct BilibiliLiveWidgetBundle: WidgetBundle {
    var body: some Widget {
        BilibiliLiveActivityWidget()
    }
}
