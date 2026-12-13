import AppKit
import SwiftUI
@preconcurrency import WebKit

struct MultiDeviceGridView: View {
    @ObservedObject var tab: Tab
    @ObservedObject var qaState: QAModeState
    let onScreenshot: () -> Void

    init(tab: Tab, qaState: QAModeState? = nil, onScreenshot: @escaping () -> Void) {
        self.tab = tab
        self.qaState = qaState ?? tab.qaState
        self.onScreenshot = onScreenshot
    }

    var body: some View {
        let preview = QAPreviewContext(tab: tab, qaState: qaState)
        MultiDeviceGridContent(tab: tab, qaState: qaState, preview: preview, onScreenshot: onScreenshot)
            .id(preview)
    }
}

private struct MultiDeviceGridContent: View {
    @ObservedObject var tab: Tab
    @ObservedObject var qaState: QAModeState
    let preview: QAPreviewContext
    let onScreenshot: () -> Void

    @State private var orientationOverrides: [ViewportPreset: Bool] = [:]
    @State private var reloadTokens: [ViewportPreset: UUID] = [:]
    @State private var syncBridge: DeviceSyncBridge

    init(tab: Tab, qaState: QAModeState, preview: QAPreviewContext, onScreenshot: @escaping () -> Void) {
        self.tab = tab
        self.qaState = qaState
        self.preview = preview
        self.onScreenshot = onScreenshot
        _syncBridge = State(initialValue: DeviceSyncBridge { [weak qaState] in
            guard let qaState else { return false }
            return qaState.isMultiDeviceActive && qaState.isSyncEnabled
        })
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color(red: 0.08, green: 0.08, blue: 0.10)
                .ignoresSafeArea()

            ScrollView([.horizontal, .vertical], showsIndicators: true) {
                HStack(alignment: .top, spacing: 28) {
                    ForEach(qaState.multiDevicePresets) { preset in
                        deviceCard(for: preset)
                    }

                    // Add Device Card
                    addDeviceCard
                }
                .padding(.horizontal, 32)
                .padding(.top, 68)
                .padding(.bottom, 40)
            }

            // Top Floating Toolbar
            gridToolbar
                .padding(.top, 12)
        }
    }

    private var gridToolbar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "rectangle.split.3x1")
                    .font(.system(size: 12, weight: .bold))
                Text("Multi-Device Grid")
                    .font(.system(size: 12, weight: .semibold))
                Text("(\(qaState.multiDevicePresets.count))")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.white.opacity(0.5))
            }
            .foregroundColor(.white)

            Divider()
                .frame(height: 16)
                .background(Color.white.opacity(0.2))

            // Sync toggle
            Button {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                    qaState.isSyncEnabled.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: qaState.isSyncEnabled ? "link" : "link.badge.plus")
                        .font(.system(size: 11))
                    Text(qaState.isSyncEnabled ? "Sync ON" : "Sync OFF")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundColor(qaState.isSyncEnabled ? Color.green : .white.opacity(0.6))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(qaState.isSyncEnabled ? Color.green.opacity(0.15) : Color.white.opacity(0.1))
                .clipShape(Capsule())
            }
            .buttonStyle(PlainButtonStyle())
            .help("Toggle synchronized scroll & click across all devices")

            Divider()
                .frame(height: 16)
                .background(Color.white.opacity(0.2))

            // Zoom Controls
            HStack(spacing: 5) {
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        qaState.gridScale = max(0.4, qaState.gridScale - 0.15)
                    }
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white.opacity(0.8))
                        .frame(width: 20, height: 20)
                        .background(Color.white.opacity(0.1))
                        .clipShape(Circle())
                }
                .buttonStyle(PlainButtonStyle())

                Text("\(Int(qaState.gridScale * 100))%")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.85))
                    .frame(minWidth: 38)

                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        qaState.gridScale = min(1.2, qaState.gridScale + 0.15)
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white.opacity(0.8))
                        .frame(width: 20, height: 20)
                        .background(Color.white.opacity(0.1))
                        .clipShape(Circle())
                }
                .buttonStyle(PlainButtonStyle())

                // Quick zoom presets
                HStack(spacing: 2) {
                    ForEach([0.5, 0.75, 1.0], id: \.self) { targetScale in
                        Button {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                qaState.gridScale = targetScale
                            }
                        } label: {
                            Text("\(Int(targetScale * 100))")
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundColor(abs(qaState.gridScale - targetScale) < 0.05 ? Color
                                    .accentColor : .white.opacity(0.5))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 2)
                                .background(abs(qaState.gridScale - targetScale) < 0.05 ? Color.accentColor
                                    .opacity(0.2) : Color.white.opacity(0.06))
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        }
                        .buttonStyle(PlainButtonStyle())
                    }
                }
            }

            Divider()
                .frame(height: 16)
                .background(Color.white.opacity(0.2))

            // Screenshot button
            Button {
                onScreenshot()
            } label: {
                Image(systemName: "camera")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white.opacity(0.85))
            }
            .buttonStyle(PlainButtonStyle())
            .help("Capture Screenshot")

            Divider()
                .frame(height: 16)
                .background(Color.white.opacity(0.2))

            // Exit Multi-Device Grid
            Button {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                    qaState.isMultiDeviceActive = false
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.white.opacity(0.7))
            }
            .buttonStyle(PlainButtonStyle())
            .help("Exit Multi-Device Grid")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            Capsule()
                .fill(Color(red: 0.12, green: 0.12, blue: 0.14).opacity(0.94))
                .overlay(Capsule().stroke(Color.white.opacity(0.15), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 16, y: 8)
        )
    }

    @ViewBuilder
    private func deviceCard(for preset: ViewportPreset) -> some View {
        let isLandscape = orientationOverrides[preset] ?? qaState.isLandscape
        let dims = qaState.dimensions(for: preset, landscape: isLandscape) ?? CGSize(width: 375, height: 667)
        let scale = qaState.gridScale
        let scaledWidth = dims.width * scale
        let scaledHeight = dims.height * scale

        VStack(spacing: 8) {
            // Header strip
            HStack(spacing: 6) {
                Image(systemName: preset.iconName)
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.7))
                Text(preset.shortName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                Text("\(Int(dims.width)) × \(Int(dims.height))")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.white.opacity(0.5))

                Spacer()

                // Reload button
                Button {
                    reloadTokens[preset] = UUID()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.white.opacity(0.6))
                }
                .buttonStyle(PlainButtonStyle())
                .help("Reload this device")

                // Rotate orientation
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        orientationOverrides[preset] = !isLandscape
                    }
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(isLandscape ? Color.accentColor : .white.opacity(0.6))
                }
                .buttonStyle(PlainButtonStyle())
                .help("Rotate device")

                // Remove device from grid
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        qaState.removeMultiDevicePreset(preset)
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.45))
                }
                .buttonStyle(PlainButtonStyle())
                .help("Remove from grid")
            }
            .padding(.horizontal, 8)
            .frame(width: max(scaledWidth, 180))

            // Device Frame with isolated web content
            ZStack(alignment: .topLeading) {
                deviceContent(for: preset, viewport: dims, scale: scale)
            }
            .frame(width: scaledWidth, height: scaledHeight)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.white.opacity(0.16), lineWidth: 1.2)
            )
            .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
        }
    }

    /// Devices render with the Space's own engine.
    @ViewBuilder
    private func deviceContent(for preset: ViewportPreset, viewport: CGSize, scale: CGFloat) -> some View {
        switch preview.engineKind {
        case .webkit:
            MultiDeviceWebViewHost(
                url: tab.currentPageURL ?? tab.url,
                preset: preset,
                preview: preview,
                syncBridge: syncBridge,
                reloadTrigger: reloadTokens[preset]
            )
            .frame(width: viewport.width, height: viewport.height)
            .scaleEffect(scale, anchor: .topLeading)
        case .chromium:
            // Chromium scales the device viewport itself; a scale effect on top
            // would scale its layers twice.
            MultiDeviceChromiumHost(
                url: tab.currentPageURL ?? tab.url,
                preset: preset,
                viewport: viewport,
                scale: scale,
                preview: preview,
                syncBridge: syncBridge,
                reloadTrigger: reloadTokens[preset]
            )
            .frame(width: viewport.width * scale, height: viewport.height * scale)
        }
    }

    private var addDeviceCard: some View {
        let scale = qaState.gridScale
        let cardHeight = max(240 * scale, 200)

        return Menu {
            ForEach(ViewportPreset.allCases
                .filter { $0 != .default && !qaState.multiDevicePresets.contains($0) })
            { preset in
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        qaState.addMultiDevicePreset(preset)
                    }
                } label: {
                    Label(preset.label, systemImage: preset.iconName)
                }
            }
        } label: {
            VStack(spacing: 12) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 26))
                    .foregroundColor(.white.opacity(0.5))
                Text("Add Viewport")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white.opacity(0.7))
            }
            .frame(width: 160 * scale, height: cardHeight)
            .background(Color.white.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.white.opacity(0.12), style: StrokeStyle(lineWidth: 1.5, dash: [6]))
            )
        }
        .menuStyle(BorderlessButtonMenuStyle())
    }
}

// MARK: - MultiDeviceWebViewHost

private struct MultiDeviceWebViewHost: NSViewRepresentable {
    let url: URL
    let preset: ViewportPreset
    let preview: QAPreviewContext
    let syncBridge: DeviceSyncBridge
    /// Changes when the user reloads the device; nil until then.
    let reloadTrigger: UUID?

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let syncBridge: DeviceSyncBridge
        var currentURL: URL?
        var lastReloadTrigger: UUID?

        init(syncBridge: DeviceSyncBridge) {
            self.syncBridge = syncBridge
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if navigationAction.targetFrame == nil {
                webView.load(navigationAction.request)
            }
            return nil
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(syncBridge: syncBridge)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let profile = BrowserEngine.shared.makeProfile(
            engineKind: .webkit, identifier: preview.spaceID, isPrivate: preview.isPrivate
        )
        config.websiteDataStore = profile.dataStore
        context.coordinator.syncBridge.install(in: config.userContentController)

        let webView = WKWebView(frame: .zero, configuration: config)
        context.coordinator.currentURL = url
        context.coordinator.lastReloadTrigger = reloadTrigger
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator

        let ua = switch preset {
        case .mobileS, .mobileM, .mobileL:
            "Mozilla/5.0 (iPhone; CPU iPhone OS 18_3 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.3 Mobile/15E148 Safari/604.1"
        case .tablet:
            "Mozilla/5.0 (iPad; CPU OS 18_3 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.3 Mobile/15E148 Safari/604.1"
        default:
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.3 Safari/605.1.15"
        }
        webView.customUserAgent = ua
        context.coordinator.syncBridge.register(webView)
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        let coordinator = context.coordinator
        let shouldReload = coordinator.lastReloadTrigger != reloadTrigger
        coordinator.lastReloadTrigger = reloadTrigger
        if coordinator.currentURL != url {
            coordinator.currentURL = url
            nsView.load(URLRequest(url: url))
        } else if shouldReload {
            nsView.reload()
        }
    }

    static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        coordinator.syncBridge.unregister(nsView)
        nsView.navigationDelegate = nil
        nsView.uiDelegate = nil
        nsView.configuration.userContentController.removeScriptMessageHandler(forName: DeviceSyncBridge.messageName)
        nsView.stopLoading()
    }
}
