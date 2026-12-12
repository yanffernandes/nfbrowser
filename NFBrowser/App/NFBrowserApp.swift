import AppKit
import Foundation
import SwiftData
import SwiftUI

@MainActor
final class BrowserWindowRegistry {
    static let shared = BrowserWindowRegistry()
    private let managers = NSMapTable<NSWindow, DialogManager>.weakToWeakObjects()

    func register(_ manager: DialogManager, for window: NSWindow) {
        managers.setObject(manager, forKey: window)
    }

    func unregister(_ window: NSWindow) {
        managers.removeObject(forKey: window)
    }

    func frontBrowser(in windows: [NSWindow]) -> NSWindow? {
        windows.first { managers.object(forKey: $0) != nil }
    }

    /// Settings and utility windows have no browser dialog host to answer a deferred quit.
    func requestQuit(
        in windows: [NSWindow],
        present: (NSWindow, DialogManager) -> Void
    ) -> NSApplication.TerminateReply {
        guard let window = frontBrowser(in: windows), let manager = managers.object(forKey: window) else {
            return .terminateNow
        }
        present(window, manager)
        return .terminateLater
    }
}

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Disable automatic window tabbing for all NSWindow instances
        NSWindow.allowsAutomaticWindowTabbing = false
        AppearanceManager.shared.updateAppearance()
        #if DEBUG
            Bundle(path: "/Applications/InjectionIII.app/Contents/Resources/macOSInjection.bundle")?.load()
            Bundle(path: "/Applications/InjectionIII.app/Contents/Resources/macOSSwiftUISupport.bundle")?.load()
            ChromiumSmokeTest.runIfRequested()
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) {
        NFChromiumRuntime.shared.shutdown()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        BrowserWindowRegistry.shared.requestQuit(in: sender.orderedWindows.filter(\.isVisible)) { window, dialogs in
            window.makeKeyAndOrderFront(nil)
            dialogs.confirm(
                title: "Quit NF Browser?",
                message: "Are you sure you want to quit?",
                iconImage: Image("NFLabColorLogo"),
                confirmLabel: "Quit",
                variant: .destructive,
                onConfirm: { sender.reply(toApplicationShouldTerminate: true) },
                onCancel: { sender.reply(toApplicationShouldTerminate: false) }
            )
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        handleIncomingURLs(urls)
    }

    func getWindow() -> NSWindow {
        let windows = NSApp.orderedWindows + NSApp.windows.filter(\.isMiniaturized)
        if let browser = BrowserWindowRegistry.shared.frontBrowser(in: windows) {
            return browser
        }
        // A window can receive its first link before SwiftUI has registered the dialog host.
        if let opening = windows.first(where: { $0.identifier?.rawValue.hasPrefix("normal-") == true }) {
            return opening
        }
        return WindowFactory.makeMainWindow(rootView: NFBrowserRoot().environmentObject(DefaultBrowserManager.shared))
    }

    func handleIncomingURLs(_ urls: [URL]) {
        let window = getWindow()
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.makeKeyAndOrderFront(nil)
        for url in urls {
            let userInfo: [AnyHashable: Any] = ["url": url]
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .openURL, object: window, userInfo: userInfo)
            }
        }
    }
}

class AppState: ObservableObject {
    @Published var showLauncher: Bool = false
    @Published var launcherSearchText: String = ""
    @Published var showFinderIn: UUID?
    @Published var isFloatingTabSwitchVisible: Bool = false
    @Published var isFullscreen: Bool = false
    @Published var isURLBarEditing: Bool = false
    @Published var showHistory: Bool = false
}

struct NFBrowserApp: App {
    typealias OraApp = NFBrowserApp
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    /// Shared model container that uses the same configuration as the main browser
    private let sharedModelContainer: ModelContainer? =
        try? ModelConfiguration.createOraContainer(isPrivate: false)

    var body: some Scene {
        WindowGroup(id: "normal") {
            NFBrowserRoot()
                .frame(minWidth: 500, minHeight: 360)
                .environmentObject(DefaultBrowserManager.shared)
        }
        .defaultSize(width: 1440, height: 900)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .handlesExternalEvents(matching: [])

        WindowGroup("Private", id: "private") {
            NFBrowserRoot(isPrivate: true)
                .frame(minWidth: 500, minHeight: 360)
                .environmentObject(DefaultBrowserManager.shared)
        }
        .defaultSize(width: 1440, height: 900)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .handlesExternalEvents(matching: [])

        WindowGroup("Settings", id: "settings") {
            if let sharedModelContainer {
                SettingsWindowRoot()
                    .environmentObject(AppearanceManager.shared)
                    .environmentObject(UpdateService.shared)
                    .environmentObject(DefaultBrowserManager.shared)
                    .modelContainer(sharedModelContainer)
            } else {
                // Fallback UI when SwiftData is completely broken
                VStack {
                    Text("Settings Unavailable")
                        .font(.title)
                }
                .padding()
                .frame(width: 400, height: 300)
            }
        }
        .windowToolbarStyle(UnifiedCompactWindowToolbarStyle())
        .windowResizability(.contentSize)
        .defaultSize(width: 980, height: 640)
        .commands { NFBrowserCommands() }
    }
}
