import SwiftUI

/// Apple Liquid Glass on iOS 26, material fallback below.
struct LiveGlassModifier: ViewModifier {
    var radius: CGFloat
    var interactive: Bool
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if interactive {
                content.glassEffect(.regular.interactive(), in: shape)
            } else {
                content.glassEffect(.regular, in: shape)
            }
        } else {
            content
                .background {
                    shape.fill(.ultraThinMaterial)
                        .overlay {
                            shape.stroke(
                                LinearGradient(
                                    colors: [.white.opacity(0.45), .white.opacity(0.12), .white.opacity(0.25)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.85
                            )
                        }
                        .shadow(color: .black.opacity(0.05), radius: 9, x: 0, y: 4)
                }
                .clipShape(shape)
        }
    }
}

extension View {
    func liveGlass(radius: CGFloat = 20, interactive: Bool = true) -> some View {
        modifier(LiveGlassModifier(radius: radius, interactive: interactive))
    }
}

struct LiveBadge: View {
    var body: some View {
        Text("LIVE")
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.red, in: Capsule())
    }
}
