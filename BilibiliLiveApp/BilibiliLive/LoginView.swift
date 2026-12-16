import SwiftUI
import CoreImage.CIFilterBuiltins

struct LoginView: View {
    @EnvironmentObject private var session: SessionStore
    @Environment(\.dismiss) private var dismiss

    @State private var qrImage: UIImage?
    @State private var statusText = "正在生成二维码…"
    @State private var isExpired = false
    @State private var generation = 0

    var body: some View {
        NavigationStack {
            ZStack {
                PinkGlassBackground()

                if session.isLoggedIn {
                    accountView
                } else {
                    qrView
                }
            }
            .navigationTitle(session.isLoggedIn ? "账号" : "登录 Bilibili")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .task(id: generation) {
            guard !session.isLoggedIn else { return }
            await runLoginFlow()
        }
    }

    private var qrView: some View {
        GeometryReader { proxy in
            // Landscape height is short: shrink the QR so the title,
            // status and refresh button stay on screen; the ScrollView
            // is the safety net on very short heights.
            let qrSide = min(230, max(150, proxy.size.height - 210))
            ScrollView {
                VStack(spacing: proxy.size.width > proxy.size.height ? 14 : 22) {
            Spacer(minLength: 8)
            Group {
                if let qrImage {
                    Image(uiImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                } else {
                    ProgressView()
                        .controlSize(.large)
                }
            }
            .frame(width: qrSide, height: qrSide)
            .padding(18)
            .background(.white, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 18, x: 0, y: 8)

            VStack(spacing: 8) {
                Text("用 Bilibili App 扫码登录")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(deepRose)
                Text(statusText)
                    .font(.subheadline)
                    .foregroundStyle(deepRose.opacity(0.85))
                    .multilineTextAlignment(.center)
            }

            if isExpired {
                Button {
                    isExpired = false
                    generation += 1
                } label: {
                    Text("刷新二维码")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 11)
                }
                .blueGlass(radius: 999)
            }
            Spacer(minLength: 8)
            Text("登录后才能看到你关注的 UP 正在直播")
                .font(.footnote)
                .foregroundStyle(deepRose.opacity(0.85))
                .padding(.bottom, 24)
                }
                .padding(.horizontal, 24)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
        }
    }

    private var accountView: some View {
        VStack(spacing: 20) {
            Spacer()
            AsyncImage(url: session.user?.faceURL) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Image(systemName: "person.crop.circle.fill")
                    .resizable()
                    .foregroundStyle(.white)
            }
            .frame(width: 104, height: 104)
            .clipShape(Circle())
            .overlay { Circle().stroke(.white.opacity(0.6), lineWidth: 1) }
            .shadow(color: .black.opacity(0.15), radius: 14, x: 0, y: 6)

            Text(session.user?.uname ?? "已登录")
                .font(.title2.weight(.bold))
                .foregroundStyle(deepRose)

            Button(role: .destructive) {
                session.logout()
                generation += 1
            } label: {
                Text("退出登录")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 26)
                    .padding(.vertical, 12)
            }
            .blueGlass(radius: 999)
            Spacer()
        }
        .padding(.horizontal, 24)
    }

    private func runLoginFlow() async {
        statusText = "正在生成二维码…"
        qrImage = nil
        do {
            let (url, key) = try await BilibiliAPI.shared.generateQR()
            qrImage = makeQRCode(from: url)
            statusText = "打开 Bilibili App，扫一扫这个二维码"
            while !Task.isCancelled {
                try await Task.sleep(nanoseconds: 2_000_000_000)
                if Task.isCancelled { return }
                switch try await BilibiliAPI.shared.pollQR(key: key) {
                case .waiting:
                    break
                case .scanned:
                    statusText = "已扫码，请在手机上确认登录"
                case .expired:
                    statusText = "二维码过期了，刷新一下再扫"
                    isExpired = true
                    return
                case .success(let cookie):
                    session.setCookie(cookie)
                    BilibiliAPI.shared.cookie = cookie
                    if let user = try? await BilibiliAPI.shared.currentUser() {
                        session.setUser(user)
                    }
                    statusText = "登录成功"
                    dismiss()
                    return
                }
            }
        } catch {
            if !Task.isCancelled {
                statusText = (error as? LocalizedError)?.errorDescription ?? "二维码生成失败，点刷新重试"
                isExpired = true
            }
        }
    }

    private func makeQRCode(from string: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        let context = CIContext()
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
