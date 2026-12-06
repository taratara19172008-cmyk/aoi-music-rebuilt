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
    @State private var showInitAlert = false

    private func accentSwatch(index: Int, hex: String) -> some View {
        let selected = settings.accentIndex == index && !settings.useCustomAccent
        let ring: Color = selected ? .primary : .white.opacity(0.55)
        return Circle()
            .fill(Color(hex: hex))
            .frame(width: 29, height: 29)
            .overlay(Circle().stroke(ring, lineWidth: selected ? 2.5 : 0.8))
            .shadow(color: Color(hex: hex).opacity(0.25), radius: 5, y: 2)
            .onTapGesture { settings.accentIndex = index; settings.useCustomAccent = false }
            .accessibilityLabel(hex)
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    SettingsGlassSection(title: AoiStrings.value("account")) {
                        HStack {
                            Label(AoiStrings.value("authorizationStatus"), systemImage: "person.crop.circle")
                            Spacer()
                            Text(bridge.isAuthorized ? "\(AoiStrings.value("connected")) · \(bridge.storefront)" : AoiStrings.value("notConnected"))
                                .foregroundStyle(bridge.isAuthorized ? .green : .secondary)
                        }
                        if bridge.isAuthorized {
                            Button(role: .destructive) { player.unauthorize() } label: {
                                Label(AoiStrings.value("logout"), systemImage: "rectangle.portrait.and.arrow.right")
                            }
                        } else {
                            Button {
                                if bridge.isReady {
                                    player.authorize()
                                } else {
                                    bridge.retryInitialization()
                                    showInitAlert = true
                                }
                            } label: {
                                Label(AoiStrings.value("login"), systemImage: "apple.logo")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }

                    SettingsGlassSection(title: AoiStrings.value("appearance")) {
                        Text(AoiStrings.value("accent")).font(.subheadline.weight(.medium))
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7), spacing: 9) {
                            ForEach(Array(settings.accentHexes.enumerated()), id: \.offset) { index, hex in
                                accentSwatch(index: index, hex: hex)
                            }
                        }
                        Divider().overlay(.white.opacity(0.18))
                        TextField(AoiStrings.value("customAccent"), text: $customHex)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .padding(10)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                        Button(AoiStrings.value("applyAccent")) {
                            settings.customAccentHex = customHex
                            settings.useCustomAccent = true
                        }
                        Picker(AoiStrings.value("language"), selection: $settings.language) {
                            Text(AoiStrings.value("zhLanguage")).tag("zh")
                            Text("English").tag("en")
                        }
                        PhotosPicker(selection: $selectedPhoto, matching: .images) {
                            Label(AoiStrings.value("chooseBackground"), systemImage: "photo")
                        }
                        .onChange(of: selectedPhoto) { _, photo in
                            Task {
                                cropData = try? await photo?.loadTransferable(type: Data.self)
                                showCrop = cropData != nil
                            }
                        }
                        if settings.backgroundData != nil {
                            Button(AoiStrings.value("clearBackground"), role: .destructive) { settings.backgroundData = nil }
                        }
                    }

                    SettingsGlassSection(title: AoiStrings.value("engine")) {
                        HStack {
                            Text(AoiStrings.value("engineVersion"))
                            Spacer()
                            Text(bridge.engineVersion).monospaced().foregroundStyle(.secondary)
                        }
                        Toggle(AoiStrings.value("relay"), isOn: $settings.relayEnabled)
                            .onChange(of: settings.relayEnabled) { _, value in bridge.call("setRelayEnabled", args: [value]) }
                        Toggle(AoiStrings.value("motion"), isOn: $settings.showMotionArtwork)
                        Button { showLogs = true } label: { Label(AoiStrings.value("viewLogs"), systemImage: "doc.text.magnifyingglass") }
                        Button {
                            Task {
                                if !bridge.isReady { bridge.retryInitialization() }
                                let result = await bridge.ensureAlive()
                                bridge.appendLog("manual health check result=\(result)")
                            }
                        } label: { Label(AoiStrings.value("healthCheck"), systemImage: "heart.text.square") }
                        Button { bridge.retryInitialization() } label: {
                            Label(AoiStrings.value("engineRetry"), systemImage: "arrow.clockwise")
                        }
                    }

                    SettingsGlassSection(title: AoiStrings.value("aiService")) {
                        Picker(AoiStrings.value("provider"), selection: $ai.provider) {
                            ForEach(AIClient.Provider.allCases) { Text($0.displayName).tag($0) }
                        }
                        .onChange(of: ai.provider) { _, value in ai.model = value.defaultModel }
                        TextField(AoiStrings.value("model"), text: $ai.model)
                        if ai.provider == .custom {
                            TextField(AoiStrings.value("customEndpoint"), text: $ai.customEndpoint)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                        }
                        SecureField(AoiStrings.value("apiKey"), text: $aiKey)
                        Button(AoiStrings.value("saveKey")) {
                            do {
                                try ai.setKey(aiKey)
                                aiKey = ""
                                savedKey = true
                            } catch { bridge.appendLog(error.localizedDescription) }
                        }
                        if savedKey { Text(AoiStrings.value("keySaved")).font(.caption).foregroundStyle(.green) }
                    }

                    SettingsGlassSection(title: AoiStrings.value("diagnostics")) {
                        DiagnosticRow(title: AoiStrings.value("storefront"), value: player.storefront)
                        DiagnosticRow(title: AoiStrings.value("musicKitAuth"), value: bridge.isAuthorized ? AoiStrings.value("authorized") : AoiStrings.value("notAuthorized"))
                        DiagnosticRow(title: AoiStrings.value("engineReady"), value: bridge.isReady ? AoiStrings.value("readyStatus") : AoiStrings.value("notReadyStatus"))
                        DiagnosticRow(title: AoiStrings.value("engineStage"), value: AoiStrings.engineStage(bridge.initializationStage))
                        if !bridge.initializationDetail.isEmpty {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(AoiStrings.value("engineDetail")).font(.caption).foregroundStyle(.secondary)
                                Text(bridge.initializationDetail).font(.caption.monospaced()).textSelection(.enabled)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if let lastError = bridge.lastError, !lastError.isEmpty {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("Error").font(.caption).foregroundStyle(.secondary)
                                Text(lastError).font(.caption.monospaced()).foregroundStyle(.red).textSelection(.enabled)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 32)
            }
            .background(AoiBackgroundView(imageData: settings.backgroundData))
            .scrollContentBackground(.hidden)
            .navigationTitle(AoiStrings.value("settings"))
            .navigationBarTitleDisplayMode(.large)
            .toolbarBackground(.regularMaterial, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .sheet(isPresented: $showLogs) { LogsView().presentationBackground(.ultraThinMaterial) }
            .sheet(isPresented: $showCrop) {
                if let cropData {
                    BackgroundCropSheet(sourceData: cropData) { settings.backgroundData = $0; showCrop = false }
                        .presentationBackground(.ultraThinMaterial)
                }
            }
            .alert(AoiStrings.value("engine"), isPresented: $showInitAlert) {
                Button(AoiStrings.value("done"), role: .cancel) {}
            } message: {
                Text("\(AoiStrings.engineStage(bridge.initializationStage))\n\(bridge.initializationDetail)")
            }
        }
    }
}

private struct SettingsGlassSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(title).font(.headline)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(15)
        .aoiGlass(radius: 22, interactive: false)
    }
}

private struct DiagnosticRow: View {
    let title: String
    let value: String
    var body: some View {
        HStack {
            Text(title)
            Spacer(minLength: 12)
            Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }
}

private struct LogsView: View {
    @ObservedObject private var bridge = EngineBridge.shared
    @Environment(\.dismiss) private var dismiss
    @State private var displayedLogs: [String] = []
    // Open paused so the user can inspect and capture a stable log snapshot.
    @State private var isPaused = true
    @State private var didCopy = false

    private var pauseLabel: String {
        AppSettings.shared.language == "zh" ? (isPaused ? "继续" : "暂停") : (isPaused ? "Resume" : "Pause")
    }
    private var copyLabel: String {
        AppSettings.shared.language == "zh" ? (didCopy ? "已复制" : "复制全部日志") : (didCopy ? "Copied" : "Copy All Logs")
    }

    var body: some View {
        NavigationStack {
            List(displayedLogs.reversed(), id: \.self) { line in
                Text(line).font(.system(.caption2, design: .monospaced)).textSelection(.enabled)
                    .listRowBackground(Color.clear)
            }
            .scrollContentBackground(.hidden)
            .background(AoiBackgroundView(imageData: AppSettings.shared.backgroundData))
            .navigationTitle(AoiStrings.value("logTitle"))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(AoiStrings.value("done")) { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        isPaused.toggle()
                        if !isPaused { displayedLogs = bridge.logs }
                    } label: {
                        Label(pauseLabel, systemImage: isPaused ? "play.fill" : "pause.fill")
                    }
                    Button {
                        UIPasteboard.general.string = displayedLogs.joined(separator: "\n")
                        didCopy = true
                    } label: {
                        Label(copyLabel, systemImage: didCopy ? "checkmark" : "doc.on.doc")
                    }
                }
            }
            .onAppear { displayedLogs = bridge.logs }
            .onChange(of: bridge.logs) { _, latest in
                guard !isPaused else { return }
                displayedLogs = latest
            }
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
                        let height = min(proxy.size.height - 10, 500)
                        let width = height * 9 / 19.5
                        let scale = max(width / image.size.width, height / image.size.height) * zoom
                        let drawWidth = image.size.width * scale
                        let drawHeight = image.size.height * scale
                        ZStack {
                            Color.black
                            Image(uiImage: image)
                                .resizable()
                                .frame(width: drawWidth, height: drawHeight)
                                .position(x: width / 2 + offset.width, y: height / 2 + offset.height)
                        }
                        .frame(width: width, height: height)
                        .clipShape(RoundedRectangle(cornerRadius: 20))
                        .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.8), lineWidth: 1))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .onAppear { viewport = CGSize(width: width, height: height) }
                        .gesture(DragGesture().onChanged { value in
                            let maxX = max(0, (drawWidth - width) / 2)
                            let maxY = max(0, (drawHeight - height) / 2)
                            offset = CGSize(
                                width: min(max(dragStart.width + value.translation.width, -maxX), maxX),
                                height: min(max(dragStart.height + value.translation.height, -maxY), maxY)
                            )
                        }.onEnded { _ in dragStart = offset })
                    }
                    Text(AoiStrings.value("cropInstruction"))
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    VStack {
                        HStack { Text(AoiStrings.value("zoom")); Spacer(); Text(String(format: "%.2fx", zoom)).monospacedDigit() }
                        Slider(value: $zoom, in: 1...3)
                    }
                    .padding(.horizontal, 24)
                } else {
                    ContentUnavailableView(AoiStrings.value("imageUnavailable"), systemImage: "photo")
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 20)
            .navigationTitle(AoiStrings.value("cropTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button(AoiStrings.value("cancel")) { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(AoiStrings.value("save")) { if let data = render() { onSave(data) } }
                        .disabled(source == nil)
                }
            }
        }
    }

    private func render() -> Data? {
        guard let image = source else { return nil }
        let logical = CGSize(width: 9, height: 19.5)
        let scale = max(logical.width / image.size.width, logical.height / image.size.height) * zoom
        let drawWidth = image.size.width * scale
        let drawHeight = image.size.height * scale
        let sx = viewport.width / logical.width
        let sy = viewport.height / logical.height
        let rect = CGRect(
            x: (logical.width - drawWidth) / 2 + offset.width / max(sx, 0.001),
            y: (logical.height - drawHeight) / 2 + offset.height / max(sy, 0.001),
            width: drawWidth,
            height: drawHeight
        )
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1080, height: 2340))
        return renderer.image { context in
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1080, height: 2340))
            context.cgContext.scaleBy(x: 120, y: 120)
            image.draw(in: rect)
        }.jpegData(compressionQuality: 0.92)
    }
}
