import SwiftUI
import PhotosUI
import UIKit

struct SettingsView: View {
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var bridge = EngineBridge.shared
    @ObservedObject var ai = AIClient.shared
    @ObservedObject var player = Player.shared
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var aiKey = ""
    @State private var customHex = "#E53935"
    @State private var cropData: Data?
    @State private var showCrop = false
    @State private var showLogs = false
    @State private var savedKey = false
    private func accentSwatch(index: Int, hex: String) -> some View {
        let selected = settings.accentIndex == index && !settings.useCustomAccent
        let ring: Color = selected ? .primary : .clear
        return Circle()
            .fill(Color(hex: hex))
            .frame(width: 29, height: 29)
            .overlay(Circle().stroke(ring, lineWidth: 2))
            .onTapGesture { settings.accentIndex = index; settings.useCustomAccent = false }
    }
    var body: some View {
        NavigationStack {
            Form {
                Section(AoiStrings.value("account")) {
                    HStack { Text(AoiStrings.value("authorizationStatus")); Spacer(); Text(bridge.isAuthorized ? "\(AoiStrings.value("connected")) · \(bridge.storefront)" : AoiStrings.value("notConnected")).foregroundStyle(bridge.isAuthorized ? .green : .secondary) }
                    if bridge.isAuthorized { Button(AoiStrings.value("logout"), role: .destructive) { player.unauthorize() } }
                    else { Button { player.authorize() } label: { Label(AoiStrings.value("login"), systemImage: "apple.logo") } }
                }
                Section(AoiStrings.value("appearance")) {
                    Text(AoiStrings.value("accent"))
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7), spacing: 9) {
                        ForEach(Array(settings.accentHexes.enumerated()), id: \.offset) { index, hex in
                            accentSwatch(index: index, hex: hex)
                        }
                    }
                    TextField(AoiStrings.value("customAccent"), text: $customHex).textInputAutocapitalization(.characters)
                    Button(AoiStrings.value("applyAccent")) { settings.customAccentHex = customHex; settings.useCustomAccent = true }
                    Picker(AoiStrings.value("language"), selection: $settings.language) { Text(AoiStrings.value("zhLanguage")).tag("zh"); Text("English").tag("en") }
                    PhotosPicker(selection: $selectedPhoto, matching: .images) { Label(AoiStrings.value("chooseBackground"), systemImage: "photo") }
                        .onChange(of: selectedPhoto) { _, photo in Task { cropData = try? await photo?.loadTransferable(type: Data.self); showCrop = cropData != nil } }
                    if settings.backgroundData != nil { Button(AoiStrings.value("clearBackground"), role: .destructive) { settings.backgroundData = nil } }
                }
                Section(AoiStrings.value("engine")) {
                    HStack { Text(AoiStrings.value("engineVersion")); Spacer(); Text(bridge.engineVersion).monospaced().foregroundStyle(.secondary) }
                    Toggle(AoiStrings.value("relay"), isOn: $settings.relayEnabled).onChange(of: settings.relayEnabled) { _, v in bridge.call("setRelayEnabled", args: [v]) }
                    Toggle(AoiStrings.value("motion"), isOn: $settings.showMotionArtwork)
                    Button { showLogs = true } label: { Label(AoiStrings.value("viewLogs"), systemImage: "doc.text.magnifyingglass") }
                    Button { Task { let result = await bridge.ensureAlive(); bridge.appendLog("manual health check result=\(result)") } } label: { Label(AoiStrings.value("healthCheck"), systemImage: "heart.text.square") }
                }
                Section(AoiStrings.value("aiService")) {
                    Picker(AoiStrings.value("provider"), selection: $ai.provider) { ForEach(AIClient.Provider.allCases) { Text($0.displayName).tag($0) } }.onChange(of: ai.provider) { _, value in ai.model = value.defaultModel }
                    TextField(AoiStrings.value("model"), text: $ai.model)
                    if ai.provider == .custom { TextField(AoiStrings.value("customEndpoint"), text: $ai.customEndpoint).keyboardType(.URL).textInputAutocapitalization(.never) }
                    SecureField(AoiStrings.value("apiKey"), text: $aiKey)
                    Button(AoiStrings.value("saveKey")) { do { try ai.setKey(aiKey); aiKey = ""; savedKey = true } catch { bridge.appendLog(error.localizedDescription) } }
                    if savedKey { Text(AoiStrings.value("keySaved")).font(.caption).foregroundStyle(.green) }
                }
                Section(AoiStrings.value("diagnostics")) {
                    LabeledContent(AoiStrings.value("storefront"), value: player.storefront)
                    LabeledContent(AoiStrings.value("musicKitAuth"), value: bridge.isAuthorized ? "authorized" : "not authorized")
                    LabeledContent(AoiStrings.value("engineReady"), value: bridge.isReady ? "ready" : "not ready")
                }
            }.navigationTitle(AoiStrings.value("settings"))
                .sheet(isPresented: $showLogs) { LogsView(logs: bridge.logs) }
                .sheet(isPresented: $showCrop) { if let cropData { BackgroundCropSheet(sourceData: cropData) { settings.backgroundData = $0; showCrop = false } } }
        }
    }
}

private struct LogsView: View {
    let logs: [String]
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List(logs.reversed(), id: \.self) { line in Text(line).font(.system(.caption2, design: .monospaced)).textSelection(.enabled) }
                .navigationTitle(AoiStrings.value("logTitle"))
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(AoiStrings.value("done")) { dismiss() } } }
        }
    }
}

private struct BackgroundCropSheet: View {
    let sourceData: Data
    var onSave: (Data) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var zoom = 1.0
    @State private var offset = CGSize.zero
    @State private var dragStart = CGSize.zero
    @State private var viewport = CGSize(width: 230, height: 500)
    private var source: UIImage? { UIImage(data: sourceData) }
    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if let image = source {
                    GeometryReader { proxy in
                        let h = min(proxy.size.height - 10, 500)
                        let w = h * 9 / 19.5
                        let scale = max(w / image.size.width, h / image.size.height) * zoom
                        let dw = image.size.width * scale
                        let dh = image.size.height * scale
                        ZStack {
                            Color.black
                            Image(uiImage: image).resizable().frame(width: dw, height: dh).position(x: w/2 + offset.width, y: h/2 + offset.height)
                        }.frame(width: w, height: h).clipShape(RoundedRectangle(cornerRadius: 20)).overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.8), lineWidth: 1))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .onAppear { viewport = CGSize(width: w, height: h) }
                            .gesture(DragGesture().onChanged { value in
                                let maxX = max(0, (dw-w)/2), maxY = max(0, (dh-h)/2)
                                offset = CGSize(width: min(max(dragStart.width + value.translation.width, -maxX), maxX), height: min(max(dragStart.height + value.translation.height, -maxY), maxY))
                            }.onEnded { _ in dragStart = offset })
                    }
                    Text(AoiStrings.value("cropInstruction")).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    VStack { HStack { Text(AoiStrings.value("zoom")); Spacer(); Text(String(format: "%.2fx", zoom)).monospacedDigit() }; Slider(value: $zoom, in: 1...3) }.padding(.horizontal, 24)
                } else { ContentUnavailableView(AoiStrings.value("imageUnavailable"), systemImage: "photo") }
                Spacer(minLength: 0)
            }.padding(.top, 20).navigationTitle(AoiStrings.value("cropTitle")).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button(AoiStrings.value("cancel")) { dismiss() } }
                    ToolbarItem(placement: .topBarTrailing) { Button(AoiStrings.value("save")) { if let data = render() { onSave(data) } }.disabled(source == nil) }
                }
        }
    }
    private func render() -> Data? {
        guard let image = source else { return nil }
        let logical = CGSize(width: 9, height: 19.5)
        let scale = max(logical.width / image.size.width, logical.height / image.size.height) * zoom
        let drawW = image.size.width * scale, drawH = image.size.height * scale
        let sx = viewport.width / logical.width, sy = viewport.height / logical.height
        let rect = CGRect(x: (logical.width-drawW)/2 + offset.width/max(sx, 0.001), y: (logical.height-drawH)/2 + offset.height/max(sy, 0.001), width: drawW, height: drawH)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1080, height: 2340))
        return renderer.image { ctx in UIColor.black.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 1080, height: 2340)); ctx.cgContext.scaleBy(x: 120, y: 120); image.draw(in: rect) }.jpegData(compressionQuality: 0.92)
    }
}
