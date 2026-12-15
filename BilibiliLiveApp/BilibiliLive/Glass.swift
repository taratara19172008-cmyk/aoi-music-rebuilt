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

let bilibiliBlue = Color(red: 0.133, green: 0.678, blue: 0.894)
let bilibiliPink = Color(red: 0.984, green: 0.447, blue: 0.600)
let deepRose = Color(red: 0.55, green: 0.12, blue: 0.30)

/// Bilibili-pink liquid glass page background.
struct PinkGlassBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 1.0, green: 0.82, blue: 0.89),
                    Color(red: 0.99, green: 0.62, blue: 0.76),
                    Color(red: 0.98, green: 0.50, blue: 0.68)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Circle()
                .fill(.white.opacity(0.35))
                .frame(width: 320, height: 320)
                .blur(radius: 70)
                .offset(x: -130, y: -260)
            Circle()
                .fill(bilibiliBlue.opacity(0.28))
                .frame(width: 300, height: 300)
                .blur(radius: 80)
                .offset(x: 150, y: 300)
        }
        .ignoresSafeArea()
    }
}

/// Bilibili-blue liquid glass card.
struct BlueGlassModifier: ViewModifier {
    var radius: CGFloat
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .background {
                    shape.fill(
                        LinearGradient(
                            colors: [bilibiliBlue.opacity(0.78), bilibiliBlue.opacity(0.55)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                }
                .glassEffect(.regular.tint(bilibiliBlue.opacity(0.45)).interactive(), in: shape)
                .overlay { shape.strokeBorder(.white.opacity(0.45), lineWidth: 0.8) }
        } else {
            content
                .background {
                    shape.fill(
                        LinearGradient(
                            colors: [bilibiliBlue.opacity(0.88), bilibiliBlue.opacity(0.68)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                }
                .overlay { shape.strokeBorder(.white.opacity(0.45), lineWidth: 0.8) }
                .clipShape(shape)
        }
    }
}

extension View {
    func blueGlass(radius: CGFloat = 20) -> some View {
        modifier(BlueGlassModifier(radius: radius))
    }
}
