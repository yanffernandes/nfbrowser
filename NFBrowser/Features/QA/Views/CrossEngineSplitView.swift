import SwiftUI
@preconcurrency import WebKit

struct CrossEngineSplitView: View {
    @ObservedObject var tab: Tab
    let onCaptureScreenshot: () -> Void

    var body: some View {
        let qaState = tab.qaState
        let preview = QAPreviewContext(tab: tab, qaState: qaState)
        CrossEngineSplitContent(tab: tab, qaState: qaState, preview: preview, onCaptureScreenshot: onCaptureScreenshot)
            .id(preview)
    }
}

private struct CrossEngineSplitContent: View {
    @ObservedObject var tab: Tab
    @ObservedObject var qaState: QAModeState
    let preview: QAPreviewContext
    let onCaptureScreenshot: () -> Void

    @State private var followedURL: URL?
    @State private var reloadTrigger: UUID?
    @State private var syncBridge: DeviceSyncBridge

    init(tab: Tab, qaState: QAModeState, preview: QAPreviewContext, onCaptureScreenshot: @escaping () -> Void) {
        self.tab = tab
        self.qaState = qaState
        self.preview = preview
        self.onCaptureScreenshot = onCaptureScreenshot
        _syncBridge = State(initialValue: DeviceSyncBridge { [weak qaState] in
            guard let qaState else { return false }
            return qaState.isCrossEngineActive && qaState.isSyncEnabled
        })
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color(NSColor(red: 0.08, green: 0.08, blue: 0.10, alpha: 1.0))
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // Top control bar
                controlBar
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 8)
                    .zIndex(10)

                // 50/50 Split View
                HStack(spacing: 2) {
                    // Left: WebKit Pane
                    enginePane(
                        title: "WebKit",
                        subTitle: "Safari 18.3 Engine",
                        icon: "safari",
                        engineKind: .webkit,
                        accentColor: Color.blue
                    )

                    // Right: Chromium Pane
                    enginePane(
                        title: "Chromium",
                        subTitle: "Blink · Chromium \(NFChromiumRuntime.shared.chromiumVersion)",
                        icon: "globe",
                        engineKind: .chromium,
                        accentColor: Color.green
                    )
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }
        }
        .onAppear {
            followedURL = tab.url
        }
        .onChange(of: tab.url) { _, newURL in
            if qaState.isSyncEnabled {
                followedURL = newURL
            }
        }
    }

    private var controlBar: some View {
        HStack(spacing: 12) {
            // Mode Indicator
            HStack(spacing: 6) {
                Image(systemName: "rectangle.split.2x1")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white.opacity(0.8))
                Text("Cross-Engine Compare")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
            }

            Divider()
                .frame(height: 14)
                .background(Color.white.opacity(0.2))

            // Sync Toggle
            Button {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                    qaState.isSyncEnabled.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: qaState.isSyncEnabled ? "link" : "link.slash")
                        .font(.system(size: 11))
                    Text(qaState.isSyncEnabled ? "Sync: ON" : "Sync: OFF")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundColor(qaState.isSyncEnabled ? Color.accentColor : .white.opacity(0.6))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(qaState.isSyncEnabled ? Color.accentColor.opacity(0.15) : Color.white.opacity(0.08))
                .clipShape(Capsule())
            }
            .buttonStyle(PlainButtonStyle())
            .help("Synchronize scrolling and clicks between engines")

            // Reload Both
            Button {
                reloadTrigger = UUID()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.85))
            }
            .buttonStyle(PlainButtonStyle())
            .help("Reload both engines")

            // Screenshot
            Button {
                onCaptureScreenshot()
            } label: {
                Image(systemName: "camera")
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.85))
            }
            .buttonStyle(PlainButtonStyle())
            .help("Capture screenshot")

            Spacer()

            // Close
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                    qaState.toggleCrossEngine()
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.white.opacity(0.7))
                    .frame(width: 22, height: 22)
                    .background(Color.white.opacity(0.1))
                    .clipShape(Circle())
            }
            .buttonStyle(PlainButtonStyle())
            .help("Exit Cross-Engine Compare")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            Capsule()
                .fill(Color(NSColor(red: 0.12, green: 0.12, blue: 0.15, alpha: 0.95)))
                .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
        )
    }

    private func enginePane(
        title: String,
        subTitle: String,
        icon: String,
        engineKind: BrowserEngineKind,
        accentColor: Color
    ) -> some View {
        VStack(spacing: 4) {
            // Header
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(accentColor)
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                Text(subTitle)
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.5))

                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)

            Group {
                let url = followedURL ?? tab.currentPageURL ?? tab.url
                switch engineKind {
                case .webkit:
                    WebKitEngineHost(url: url, preview: preview, syncBridge: syncBridge, reloadTrigger: reloadTrigger)
                case .chromium:
                    ChromiumEngineHost(url: url, preview: preview, syncBridge: syncBridge, reloadTrigger: reloadTrigger)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct WebKitEngineHost: NSViewRepresentable {
    let url: URL
    let preview: QAPreviewContext
    let syncBridge: DeviceSyncBridge
    let reloadTrigger: UUID?

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let syncBridge: DeviceSyncBridge
        var loadedURL: URL?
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
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.customUserAgent = BrowserPageConfiguration
            .oraDefault(engineKind: .webkit, userScripts: [], privacySettings: .init())
            .userAgent
        context.coordinator.loadedURL = url
        context.coordinator.lastReloadTrigger = reloadTrigger
        context.coordinator.syncBridge.register(webView)
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        let coordinator = context.coordinator
        let shouldReload = coordinator.lastReloadTrigger != reloadTrigger
        coordinator.lastReloadTrigger = reloadTrigger
        if coordinator.loadedURL != url {
            coordinator.loadedURL = url
            webView.load(URLRequest(url: url))
        } else if shouldReload {
            webView.reload()
        }
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.syncBridge.unregister(webView)
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: DeviceSyncBridge.messageName)
        webView.stopLoading()
    }
}

/// Chromium pane: a real Chromium browser on the Space's Chromium profile.
private struct ChromiumEngineHost: NSViewRepresentable {
    let url: URL
    let preview: QAPreviewContext
    let syncBridge: DeviceSyncBridge
    let reloadTrigger: UUID?

    final class Coordinator: NSObject, NFChromiumBrowserViewDelegate {
        let syncBridge: DeviceSyncBridge
        var loadedURL: URL?
        var lastReloadTrigger: UUID?

        init(syncBridge: DeviceSyncBridge) {
            self.syncBridge = syncBridge
        }

        func chromiumBrowserView(
            _ view: NFChromiumBrowserView,
            didReceiveDevToolsEvent method: String,
            params: [String: Any]
        ) {
            syncBridge.handleChromiumEvent(method: method, params: params, from: view)
        }

        /// Links that would open a tab stay in the pane, as in the WebKit pane.
        func chromiumBrowserView(
            _ view: NFChromiumBrowserView,
            didRequestNewTabWith url: URL,
            userGesture: Bool,
            inBackground: Bool
        ) {
            view.load(url)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(syncBridge: syncBridge)
    }

    func makeNSView(context: Context) -> NFChromiumBrowserView {
        let view = NFChromiumBrowserView.makePane(
            profileIdentifier: preview.spaceID.uuidString,
            persistent: !preview.isPrivate,
            url: url,
            setup: DeviceSyncBridge.chromiumSetup
        )
        view.delegate = context.coordinator
        view.observedDevToolsEvents = ["Runtime.bindingCalled"]
        context.coordinator.loadedURL = url
        context.coordinator.lastReloadTrigger = reloadTrigger
        context.coordinator.syncBridge.register(view)
        return view
    }

    func updateNSView(_ view: NFChromiumBrowserView, context: Context) {
        let coordinator = context.coordinator
        let shouldReload = coordinator.lastReloadTrigger != reloadTrigger
        coordinator.lastReloadTrigger = reloadTrigger
        if coordinator.loadedURL != url {
            coordinator.loadedURL = url
            view.load(url)
        } else if shouldReload {
            view.reload()
        }
    }

    static func dismantleNSView(_ view: NFChromiumBrowserView, coordinator: Coordinator) {
        coordinator.syncBridge.unregister(view)
        view.delegate = nil
        view.closeBrowser()
    }
}
