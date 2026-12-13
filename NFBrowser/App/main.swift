import AppKit

// Both engines read the scroller style from AppKit. Register a fallback before
// NSApplication starts so an explicit macOS preference (including Always) wins.
UserDefaults.standard.register(defaults: ["AppleShowScrollBars": "WhenScrolling"])

// CEF requires NSApp to be its NSApplication subclass, and SwiftUI ignores
// NSPrincipalClass, so the subclass is created before the SwiftUI app starts.
_ = NFChromiumApplication.shared
NFBrowserApp.main()
