import AppKit
import SwiftUI
import WebKit

final class BrowserPageHostView: NSView {
    private(set) weak var hostedContentView: NSView?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        autoresizesSubviews = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func host(contentView newContentView: NSView?) {
        let previousContentView = hostedContentView

        if previousContentView === newContentView, newContentView?.superview === self {
            reveal(newContentView)
            updateHostedContentViewFrame()
            return
        }

        let shouldRestoreFirstResponder = shouldTransferFirstResponder(from: previousContentView)

        // Leave the outgoing page in this window. `isHidden` tells WebKit and Chromium
        // the page is gone, and the next show waits on a fresh frame — about a second.
        // Alpha keeps the layer attached, so the switch is just which view is in front.
        if let previousContentView, previousContentView.superview === self {
            park(previousContentView)
        }

        guard let newContentView else {
            detachAllHostedContentViews()
            refreshHostingLayout()
            return
        }

        attach(newContentView)
        reveal(newContentView)
        hostedContentView = newContentView
        needsLayout = true
        newContentView.needsLayout = true

        if shouldRestoreFirstResponder {
            window?.makeFirstResponder(newContentView)
        }
    }

    private func park(_ view: NSView) {
        view.wantsLayer = true
        view.isHidden = false
        view.alphaValue = 0
        // The page stays in the window, so a playing video would keep making sound.
        // Wait briefly so picture-in-picture can claim it, then pause what is left.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak view] in
            guard let view, view.alphaValue == 0, !view.isHidden else { return }
            Self.evaluate(Self.holdMediaScript, in: view)
        }
    }

    private func reveal(_ view: NSView?) {
        guard let view else { return }
        view.wantsLayer = true
        view.isHidden = false
        view.alphaValue = 1
        if view.superview === self {
            view.frame = bounds
        }
        bringToFront(view)
        Self.evaluate(Self.resumeMediaScript, in: view)
    }

    private static let holdMediaScript = """
    (function() {
        if (document.pictureInPictureElement) return;
        var nodes = document.querySelectorAll('video, audio');
        for (var i = 0; i < nodes.length; i++) {
            var el = nodes[i];
            if (!el.paused && !el.__nfbHeld) {
                el.__nfbHeld = true;
                el.pause();
            }
        }
    })();
    """

    private static let resumeMediaScript = """
    (function() {
        var nodes = document.querySelectorAll('video, audio');
        for (var i = 0; i < nodes.length; i++) {
            var el = nodes[i];
            if (!el.__nfbHeld) continue;
            el.__nfbHeld = false;
            var play = el.play();
            if (play && play.catch) play.catch(function() {});
        }
    })();
    """

    private static func evaluate(_ script: String, in view: NSView) {
        if let webView = view as? WKWebView {
            webView.evaluateJavaScript(script, completionHandler: nil)
            return
        }
        if let chromium = view as? NFChromiumBrowserView {
            chromium.evaluateJavaScript(script, completion: nil)
        }
    }

    /// Puts `view` in front of the parked pages. It is already in this window, so
    /// AppKit only reorders the subviews and does not hide the page.
    private func bringToFront(_ view: NSView) {
        guard view.superview === self, subviews.last !== view else { return }
        addSubview(view)
    }

    private func attach(_ view: NSView) {
        configure(contentView: view)

        if let previousHost = view.superview as? BrowserPageHostView, previousHost !== self {
            previousHost.releaseHostedContentView(view)
        }

        if view.superview !== self {
            if view.superview != nil {
                view.removeFromSuperview()
            }
            addSubview(view)
        }

        view.frame = bounds
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateHostedContentViewFrame()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        updateHostedContentViewFrame()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            updateHostedContentViewFrame()
        }
    }

    override func layout() {
        super.layout()
        updateHostedContentViewFrame()
    }

    private func updateHostedContentViewFrame() {
        guard let hostedContentView else { return }
        if hostedContentView.frame != bounds {
            hostedContentView.frame = bounds
            hostedContentView.needsLayout = true
            hostedContentView.needsDisplay = true
        }
    }

    private func configure(contentView: NSView) {
        contentView.wantsLayer = true
        contentView.autoresizingMask = [.width, .height]
        // Do NOT force isOpaque or drawsAsynchronously on the hosted web view.
        // Doing so causes hardware-accelerated video surfaces to drop frames or flash black during hover/compositing
        // passes.
    }

    private func detachHostedContentView() {
        guard let hostedContentView else {
            return
        }

        if hostedContentView.superview === self {
            hostedContentView.removeFromSuperview()
        }

        self.hostedContentView = nil
    }

    private func detachAllHostedContentViews() {
        for subview in subviews {
            subview.removeFromSuperview()
        }
        hostedContentView = nil
    }

    func releaseHostedContentView(_ contentView: NSView) {
        if hostedContentView === contentView {
            hostedContentView = nil
        }
        if contentView.superview === self {
            contentView.removeFromSuperview()
        }
        refreshHostingLayout()
    }

    private func refreshHostingLayout() {
        needsLayout = true
    }

    private func shouldTransferFirstResponder(from previousContentView: NSView?) -> Bool {
        guard let previousContentView,
              let firstResponder = window?.firstResponder as? NSView
        else {
            return false
        }

        return firstResponder === previousContentView || firstResponder.isDescendant(of: previousContentView)
    }
}

struct BrowserPageView: NSViewRepresentable {
    let page: BrowserPage
    @EnvironmentObject var tabManager: TabManager
    @EnvironmentObject var historyManager: HistoryManager
    @EnvironmentObject var privacyMode: PrivacyMode

    func makeCoordinator() -> Coordinator {
        Coordinator(
            tabManager: tabManager,
            historyManager: historyManager,
            privacyMode: privacyMode
        )
    }

    func makeNSView(context: Context) -> BrowserPageHostView {
        let hostView = BrowserPageHostView(frame: .zero)
        let contentView = page.contentView
        context.coordinator.update(page: page, contentView: contentView)
        hostView.host(contentView: contentView)
        return hostView
    }

    func updateNSView(_ nsView: BrowserPageHostView, context: Context) {
        let contentView = page.contentView
        context.coordinator.update(page: page, contentView: contentView)
        nsView.host(contentView: contentView)
    }

    static func dismantleNSView(_ nsView: BrowserPageHostView, coordinator: Coordinator) {
        // Keep hosted views attached so tab switching is instantaneous
    }

    final class Coordinator: NSObject {
        weak var tabManager: TabManager?
        weak var historyManager: HistoryManager?
        weak var privacyMode: PrivacyMode?
        private weak var page: BrowserPage?
        private var mouseEventMonitor: Any?
        private weak var contentView: NSView?

        init(
            tabManager: TabManager?,
            historyManager: HistoryManager?,
            privacyMode: PrivacyMode
        ) {
            self.tabManager = tabManager
            self.historyManager = historyManager
            self.privacyMode = privacyMode
            super.init()
            startMouseEventMonitoring()
        }

        deinit {
            if let monitor = mouseEventMonitor {
                NSEvent.removeMonitor(monitor)
            }
        }

        func update(page: BrowserPage, contentView: NSView) {
            self.page = page
            self.contentView = contentView
        }

        private func startMouseEventMonitoring() {
            mouseEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.otherMouseDown]) { [weak self] event in
                guard let self,
                      let page = self.page,
                      let contentView = self.contentView,
                      self.isEventInContentView(event, contentView: contentView)
                else {
                    return event
                }

                switch event.buttonNumber {
                case 2:
                    self.handleMiddleClick(at: event.locationInWindow, contentView: contentView, page: page)
                    return nil
                case 3:
                    if page.canGoBack {
                        DispatchQueue.main.async {
                            page.goBack()
                        }
                    }
                    return nil
                case 4:
                    if page.canGoForward {
                        DispatchQueue.main.async {
                            page.goForward()
                        }
                    }
                    return nil
                default:
                    return event
                }
            }
        }

        private func handleMiddleClick(at location: NSPoint, contentView: NSView, page: BrowserPage) {
            let locationInContentView = contentView.convert(location, from: nil)
            guard locationInContentView.x.isFinite,
                  locationInContentView.y.isFinite,
                  locationInContentView.x >= 0,
                  locationInContentView.y >= 0
            else {
                return
            }

            let script = """
            (function() {
                var element = document.elementFromPoint(\(locationInContentView.x), \(locationInContentView.y));
                while (element && element.tagName !== 'A') {
                    element = element.parentElement;
                }
                return element ? element.href : null;
            })();
            """

            page.evaluateJavaScript(script) { [weak self, weak page] result, error in
                guard error == nil,
                      page != nil,
                      let urlString = result as? String,
                      let url = URL(string: urlString),
                      let tabManager = self?.tabManager,
                      let historyManager = self?.historyManager,
                      ["http", "https"].contains(url.scheme?.lowercased() ?? "")
                else {
                    return
                }

                DispatchQueue.main.async {
                    _ = tabManager.openTab(
                        url: url,
                        historyManager: historyManager,
                        insertAfter: tabManager.activeTab,
                        focusAfterOpening: false,
                        isPrivate: self?.privacyMode?.isPrivate ?? false,
                        loadSilently: true
                    )
                }
            }
        }

        private func isEventInContentView(_ event: NSEvent, contentView: NSView) -> Bool {
            let locationInWindow = event.locationInWindow
            let locationInContentView = contentView.convert(locationInWindow, from: nil)
            return contentView.bounds.contains(locationInContentView)
        }
    }
}
