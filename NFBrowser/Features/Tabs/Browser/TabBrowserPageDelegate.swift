import AppKit
import SwiftUI

final class TabBrowserPageDelegate: BrowserPageDelegate {
    weak var tab: Tab?
    weak var mediaController: MediaController?
    weak var passwordCoordinator: PasswordAutofillCoordinator?

    private var progressResetWorkItem: DispatchWorkItem?
    private lazy var mediaCapture = MediaCapturePermissions { [weak self] site, devices, answer in
        guard let self else {
            answer(false)
            return
        }
        MediaCapturePermissions.askInSheet(devices, from: site, near: tab?.browserPage?.window, answer: answer)
    }

    func browserPage(
        _ page: BrowserPage,
        decidePolicyFor navigationAction: BrowserNavigationAction
    ) -> BrowserNavigationActionDisposition {
        guard navigationAction.modifierFlags.contains(.command),
              let url = navigationAction.request.url,
              let tab,
              let tabManager = tab.tabManager,
              let historyManager = tab.historyManager,
              let downloadManager = tab.downloadManager
        else {
            return .allow
        }

        let isOpenInPeek = navigationAction.modifierFlags.contains(.shift)

        MainActor.assumeIsolated {
            if isOpenInPeek {
                tabManager.openPeek(url: url)
            } else {
                _ = tabManager.openTab(
                    url: url,
                    historyManager: historyManager,
                    downloadManager: downloadManager,
                    insertAfter: tab,
                    focusAfterOpening: false,
                    isPrivate: tab.isPrivate,
                    loadSilently: true
                )
            }
        }
        return .openInNewTab
    }

    func browserPage(_ page: BrowserPage, createPopupFor request: BrowserPopupRequest) -> BrowserPage? {
        guard let tab, let tabManager = tab.tabManager else { return nil }

        // If user held Shift+Command, they explicitly requested Peek preview
        if request.modifierFlags.contains(.command), request.modifierFlags.contains(.shift),
           let url = request.url
        {
            MainActor.assumeIsolated {
                tabManager.openPeek(url: url)
            }
            return nil
        }

        let shouldFocus = !request.modifierFlags.contains(.command)

        return MainActor.assumeIsolated {
            tabManager.createTabForNewWindow(
                request: request,
                parentTab: tab,
                focusAfterOpening: shouldFocus
            )
        }
    }

    func browserPageDidClose(_ page: BrowserPage) {
        guard let tab, let tabManager = tab.tabManager else { return }
        MainActor.assumeIsolated {
            tabManager.closeTab(tab: tab)
        }
    }

    func browserPage(_ page: BrowserPage, didRequestOpenInNewTab url: URL) {
        guard let tab,
              let tabManager = tab.tabManager,
              let historyManager = tab.historyManager,
              let downloadManager = tab.downloadManager
        else {
            return
        }

        MainActor.assumeIsolated {
            _ = tabManager.openTab(
                url: url,
                historyManager: historyManager,
                downloadManager: downloadManager,
                insertAfter: tab,
                focusAfterOpening: true,
                isPrivate: tab.isPrivate,
                loadSilently: false
            )
        }
    }

    func browserPage(_ page: BrowserPage, didUpdateNavigation event: BrowserNavigationEvent) {
        guard let tab else { return }

        switch event.phase {
        case .started:
            progressResetWorkItem?.cancel()
            tab.clearNavigationError()
            tab.maintainSnapShots()
            passwordCoordinator?.clearAutofillState()
            tab.isLoading = event.isLoading
            tab.loadingProgress = event.progress
            if let url = event.url {
                tab.updateURL(url)
            }

        case .committed:
            mediaCapture.reset()
            tab.isLoading = event.isLoading
            tab.loadingProgress = event.progress
            if let title = event.title, !title.isEmpty {
                tab.title = title
                MainActor.assumeIsolated {
                    mediaController?.syncTitleForTab(tab.id, newTitle: title)
                }
            }

        case .finished:
            tab.isLoading = event.isLoading
            tab.loadingProgress = event.progress
            if let title = event.title, !title.isEmpty {
                tab.title = title
                MainActor.assumeIsolated {
                    mediaController?.syncTitleForTab(tab.id, newTitle: title)
                }
            }
            if let url = event.url {
                tab.updateURL(url)
                let hasLocalFile = tab.faviconLocalFile.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
                if tab.favicon == nil || !hasLocalFile {
                    tab.setFavicon()
                }
                tab.updateHistory()
                tab.updateHeaderColor()
            }

            if tab.qaState.activeVisionFilter != .none {
                MainActor.assumeIsolated {
                    AccessibilityFilterService.shared.applyFilter(tab.qaState.activeVisionFilter, to: page)
                }
            }
            if tab.qaState.forcedColorScheme != .system {
                MainActor.assumeIsolated {
                    AccessibilityFilterService.shared.applyColorScheme(tab.qaState.forcedColorScheme, to: page)
                }
            }

            let workItem = DispatchWorkItem { [weak tab] in
                tab?.loadingProgress = 0
            }
            progressResetWorkItem = workItem
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: workItem)
        }
    }

    func browserPage(_ page: BrowserPage, didFailNavigationWith error: Error, failingURL: URL?) {
        tab?.setNavigationError(error, for: failingURL)
    }

    func browserPage(_ page: BrowserPage, didReceiveScriptMessage message: BrowserScriptMessage) {
        guard let tab else { return }

        switch message.name {
        case "listener":
            handleURLUpdateMessage(message.body, for: tab)
        case "linkHover":
            let hovered = (message.body as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let newHovered = hovered.isEmpty ? nil : hovered
            if tab.hoveredLinkURL != newHovered {
                tab.hoveredLinkURL = newHovered
            }
        case "mediaEvent":
            handleMediaEventMessage(message.body, for: tab)
        case "passwordManager":
            if let body = message.body as? String {
                passwordCoordinator?.handleMessage(body, pageURL: page.currentURL)
            }
        case "extensionInstaller":
            if let body = message.body as? String,
               let data = body.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let extId = json["extensionId"] as? String
            {
                let title = json["title"] as? String
                Task { @MainActor in
                    do {
                        try await ExtensionManager.shared.installFromChromeWebStore(extensionId: extId, name: title)
                        ToastManager.shared.show(
                            "\(title ?? "Extensão") instalada com sucesso!",
                            type: .success,
                            icon: .system("puzzlepiece.extension")
                        )
                    } catch {
                        ToastManager.shared.show(
                            "Erro ao instalar extensão: \(error.localizedDescription)",
                            type: .error,
                            icon: .system("exclamationmark.triangle")
                        )
                    }
                }
            }
        default:
            break
        }
    }

    func browserPage(
        _ page: BrowserPage,
        requestPermission permission: BrowserPermissionKind,
        origin: URL?,
        decisionHandler: @escaping (BrowserPermissionDecision) -> Void
    ) {
        switch permission {
        case let .mediaCapture(devices):
            mediaCapture.request(devices, from: MediaCapturePermissions.siteName(for: origin)) { granted in
                decisionHandler(granted ? .grant : .deny)
            }
        }
    }

    func allowedMediaDevices(for site: String) -> BrowserMediaDevices {
        mediaCapture.allowedDevices(for: site)
    }

    func deniedMediaDevices(for site: String) -> BrowserMediaDevices {
        mediaCapture.deniedDevices(for: site)
    }

    func resetMediaPermissions(for site: String) {
        mediaCapture.reset(for: site)
    }

    func browserPage(
        _ page: BrowserPage,
        runOpenPanelWith options: BrowserOpenPanelOptions,
        completion: @escaping ([URL]?) -> Void
    ) {
        let openPanel = NSOpenPanel()
        openPanel.canChooseFiles = true
        openPanel.canChooseDirectories = options.allowsDirectories
        openPanel.allowsMultipleSelection = options.allowsMultipleSelection
        openPanel.begin { result in
            completion(result == .OK ? openPanel.urls : nil)
        }
    }

    func browserPage(_ page: BrowserPage, runJavaScriptAlert message: String) {
        let alert = NSAlert()
        alert.messageText = "Alert"
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    func browserPage(_ page: BrowserPage, runJavaScriptConfirm message: String, completion: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = "Confirm"
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        completion(alert.runModal() == .alertFirstButtonReturn)
    }

    func browserPage(
        _ page: BrowserPage,
        runJavaScriptPrompt prompt: String,
        defaultText: String?,
        completion: @escaping (String?) -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = "Prompt"
        alert.informativeText = prompt
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")

        let textField = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        textField.stringValue = defaultText ?? ""
        alert.accessoryView = textField

        if alert.runModal() == .alertFirstButtonReturn {
            completion(textField.stringValue)
        } else {
            completion(nil)
        }
    }

    func browserPage(_ page: BrowserPage, didStartDownload download: BrowserDownloadTask) {
        MainActor.assumeIsolated {
            tab?.downloadManager?.handleDownload(download)

            guard page.isDownloadNavigation, let tab else { return }

            if page.lastCommittedURL != nil {
                tab.goBack()
            } else if let tabManager = tab.tabManager {
                tabManager.closeTab(tab: tab)
            }
        }
    }

    func takeSnapshotAfterLoad(_ page: BrowserPage) {
        guard !page.isLoading, page.contentView.bounds.width > 0 else { return }

        page.takeSnapshot(
            configuration: BrowserSnapshotConfiguration(
                rect: CGRect(x: 0, y: 0, width: page.contentView.bounds.width, height: 24),
                afterScreenUpdates: false
            )
        ) { [weak self] image, error in
            guard let self, let image, error == nil else { return }
            guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }

            let color = self.extractDominantColor(from: cgImage) ?? .black
            DispatchQueue.main.async {
                self.tab?.updateBackgroundColor(Color(nsColor: color))
                self.tab?.colorUpdated = true
            }
        }
    }

    private func handleURLUpdateMessage(_ body: Any?, for tab: Tab) {
        guard let jsonString = body as? String,
              let jsonData = jsonString.data(using: .utf8),
              let update = try? JSONDecoder().decode(URLUpdate.self, from: jsonData)
        else {
            return
        }

        let oldTitle = tab.title
        let oldURL = tab.url
        let newURL = URL(string: update.href) ?? tab.url

        let titleChanged = oldTitle != update.title && !update.title.isEmpty
        let urlChanged = oldURL != newURL

        if titleChanged {
            tab.title = update.title
        }
        if urlChanged {
            tab.updateURL(newURL)
        }
        if let faviconStr = update.favicon, !faviconStr.isEmpty, let favURL = URL(string: faviconStr) {
            if tab.favicon != favURL {
                tab.favicon = favURL
                tab.setFavicon(withURL: favURL)
            }
        } else if urlChanged {
            tab.setFavicon()
        }
        if titleChanged || urlChanged {
            tab.updateHistory()
        }

        if titleChanged {
            MainActor.assumeIsolated {
                mediaController?.syncTitleForTab(tab.id, newTitle: update.title)
            }
        }
    }

    private func handleMediaEventMessage(_ body: Any?, for tab: Tab) {
        guard let payloadBody = body as? String,
              let data = payloadBody.data(using: .utf8),
              let payload = try? JSONDecoder().decode(MediaEventPayload.self, from: data)
        else {
            return
        }

        MainActor.assumeIsolated {
            mediaController?.receive(event: payload, from: tab)
        }
    }

    private func extractDominantColor(from cgImage: CGImage) -> NSColor? {
        guard cgImage.width > 0, cgImage.height > 0 else { return nil }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        guard let data = context.data else { return nil }

        let pixels = data.assumingMemoryBound(to: UInt8.self)
        return NSColor(
            red: CGFloat(pixels[0]) / 255.0,
            green: CGFloat(pixels[1]) / 255.0,
            blue: CGFloat(pixels[2]) / 255.0,
            alpha: CGFloat(pixels[3]) / 255.0
        )
    }
}
