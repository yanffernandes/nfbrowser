import AppKit
@testable import NFBrowser
import Testing
@preconcurrency import WebKit

struct BrowserEngineAbstractionTests {
    @Test @MainActor func scrollbarsOverlayContentByDefault() {
        let defaults = UserDefaults.standard
        let fallback = defaults.volatileDomain(forName: UserDefaults.registrationDomain)
        #expect(fallback["AppleShowScrollBars"] as? String == "WhenScrolling")

        // A user who explicitly chose permanent bars must still get a track.
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
        scroll.hasVerticalScroller = true
        scroll.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 1200))
        scroll.tile()
        switch defaults.string(forKey: "AppleShowScrollBars") {
        case "WhenScrolling":
            #expect(scroll.scrollerStyle == .overlay)
            #expect(scroll.contentSize.width == scroll.bounds.width)
        case "Always":
            #expect(scroll.scrollerStyle == .legacy)
            #expect(scroll.contentSize.width < scroll.bounds.width)
        default:
            #expect(scroll.scrollerStyle == NSScroller.preferredScrollerStyle)
        }
    }

    @Test func profilesAreCachedPerEngineKind() {
        let spaceID = UUID()
        let engine = BrowserEngine.shared

        let webkit = engine.makeProfile(engineKind: .webkit, identifier: spaceID, isPrivate: false)
        let chromium = engine.makeProfile(engineKind: .chromium, identifier: spaceID, isPrivate: false)

        #expect(webkit.engineKind == .webkit)
        #expect(chromium.engineKind == .chromium)
        #expect(webkit !== chromium)
        #expect(engine.makeProfile(engineKind: .chromium, identifier: spaceID, isPrivate: false) === chromium)
    }

    @Test func chromiumProfileClearDataCompletesWithoutWebKit() async {
        let profile = BrowserEngineProfile(engineKind: .chromium, identifier: UUID(), isPrivate: false)

        await withCheckedContinuation { continuation in
            profile.clearData(ofTypes: [.all]) {
                continuation.resume()
            }
        }
    }

    @Test @MainActor func popupRequestCarriesWebKitPayload() {
        let configuration = WKWebViewConfiguration()
        let request = BrowserPopupRequest(
            url: URL(string: "https://example.com/popup"),
            modifierFlags: [.command],
            enginePayload: WebKitPopupPayload(configuration: configuration)
        )

        let payload = request.enginePayload as? WebKitPopupPayload
        #expect(payload?.configuration === configuration)
        #expect(request.modifierFlags.contains(.command))
    }

    @Test @MainActor func makePageReportsRequestedEngineKind() {
        let engine = BrowserEngine.shared
        let configuration = BrowserPageConfiguration.oraDefault(userScripts: [], privacySettings: .init())

        let webkitPage = engine.makePage(
            engineKind: .webkit,
            profile: engine.makeProfile(identifier: UUID(), isPrivate: true),
            configuration: configuration,
            delegate: nil
        )

        #expect(webkitPage.engineKind == .webkit)
        #expect(webkitPage is WebKitBrowserPage)
    }

    @Test func downloadTaskBaseKeepsProgressAndURL() {
        let progress = Progress(totalUnitCount: 10)
        let url = URL(fileURLWithPath: "/tmp/file.zip")
        let task = BrowserDownloadTask(originalURL: url, progress: progress)

        #expect(task.progress === progress)
        #expect(task.originalURL == url)
        task.cancel()
    }
}
