import AppKit
import SwiftData

/// Finds the browsers on this Mac, reads what the person picks, and says what came over.
@MainActor
enum BrowserImportCoordinator {
    struct Source: Identifiable, Hashable {
        enum Kind: Hashable {
            case arc
            case chromium(ChromiumBrowserImporter.Browser)
            case firefox(FirefoxBrowserImporter.Browser)
            case safari
            case file(URL)
        }

        let kind: Kind
        let name: String
        let bundleID: String?
        var id: String {
            switch kind {
            case let .file(url): return url.path
            default: return name
            }
        }

        var icon: NSImage {
            if let bundleID, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                return NSWorkspace.shared.icon(forFile: app.path)
            }
            return NSWorkspace.shared.icon(for: .commaSeparatedText)
        }

        var offersSignIns: Bool {
            switch kind {
            case .safari, .file: return false
            case .arc, .chromium, .firefox: return true
            }
        }
    }

    struct Summary {
        let source: String
        var passwords = 0
        var skippedPasswords = 0
        var bookmarks = 0
        var history = 0
        var signedInSites = 0
        var bookmarkSpace: String?
        var homeSpace: String?
        var problems: [BrowserImportProblem] = []
        var notes: [String] = []

        var broughtAny: Bool {
            passwords + bookmarks + history + signedInSites > 0
        }

        var sentence: String {
            var parts: [String] = []
            if passwords > 0 {
                parts.append("\(passwords) passwords")
            }
            if bookmarks > 0 {
                parts.append("\(bookmarks) bookmarks")
            }
            if history > 0 {
                parts.append("\(history) pages of history")
            }
            var lines: [String] = []
            if parts.isEmpty {
                lines.append(signedInSites > 0
                    ? "Brought over sign-ins for \(signedInSites) sites from \(source)."
                    : "Nothing new to bring over from \(source).")
            } else {
                lines.append("Imported \(BrowserImportCoordinator.list(parts)) from \(source).")
                if signedInSites > 0 {
                    lines.append("Brought over sign-ins for \(signedInSites) sites.")
                }
            }
            if let bookmarkSpace, bookmarks > 0 {
                lines.append("Bookmarks are pinned in \(bookmarkSpace).")
            }
            if let homeSpace {
                var landed: [String] = []
                if passwords > 0 {
                    landed.append("passwords")
                }
                if history > 0 {
                    landed.append("history")
                }
                if signedInSites > 0 {
                    landed.append("sign-ins")
                }
                if !landed.isEmpty {
                    let landedText = BrowserImportCoordinator.list(landed)
                    let sentence = landedText.prefix(1).uppercased() + landedText.dropFirst()
                    lines.append(sentence + " went into \(homeSpace).")
                }
            }
            if skippedPasswords > 0 {
                lines.append("Skipped \(skippedPasswords) passwords already saved.")
            }
            return lines.joined(separator: " ") + notes.map { " \($0)" }.joined()
        }
    }

    static func detectedSources() -> [Source] {
        var sources: [Source] = []
        for browser in ChromiumBrowserImporter.browsers where ChromiumBrowserImporter.isInstalled(browser) {
            if browser.name == "Arc" {
                sources.append(Source(kind: .arc, name: "Arc", bundleID: browser.bundleID))
                continue
            }
            appendChromium(browser, to: &sources)
        }
        if NSWorkspace.shared.urlForApplication(withBundleIdentifier: SafariBrowserImporter.bundleID) != nil {
            sources.append(Source(kind: .safari, name: "Safari", bundleID: SafariBrowserImporter.bundleID))
        }
        for browser in FirefoxBrowserImporter.browsers where FirefoxBrowserImporter.isInstalled(browser) {
            sources.append(Source(kind: .firefox(browser), name: browser.name, bundleID: browser.bundleID))
        }
        return sources
    }

    static func fileSource(_ url: URL) -> Source {
        Source(kind: .file(url), name: url.lastPathComponent, bundleID: nil)
    }

    static func suggested(_ sources: [Source]) -> Set<String> {
        let browsers = sources.filter {
            if case .file = $0.kind {
                false
            } else {
                true
            }
        }
        guard !browsers.isEmpty else { return [] }
        let defaultBrowser = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!)
            .flatMap { Bundle(url: $0)?.bundleIdentifier }
        let matches = browsers.filter { $0.bundleID == defaultBrowser }
        return Set((matches.isEmpty ? Array(browsers.prefix(1)) : matches).map(\.id))
    }

    static func preview(_ source: Source) async -> String {
        let kind = source.kind
        return await Task.detached(priority: .utility) {
            switch kind {
            case .arc:
                return "Spaces, tabs, folders, favorites, history, downloads, passwords and sign-ins"
            case let .chromium(browser):
                return chromiumPreview(browser)
            case let .firefox(browser):
                return firefoxPreview(browser)
            case .safari:
                return SafariBrowserImporter.hasAccess
                    ? "Bookmarks and history. Passwords come from an export."
                    : "Export browsing data from Safari, or allow NF Browser to read it."
            case .file:
                return "A passwords file or a Safari export"
            }
        }.value
    }

    static func run(
        _ source: Source,
        _ choice: ChromiumBrowserImporter.Choice,
        primaryPassword: String,
        activeContainer: TabContainer?,
        modelContext: ModelContext,
        historyManager: HistoryManager
    ) async -> Summary {
        let kind = source.kind
        let batch = await Task.detached(priority: .userInitiated) { () -> BrowserImportBatch in
            switch kind {
            case .arc:
                return BrowserImportBatch()
            case let .chromium(browser):
                return ChromiumBrowserImporter.read(browser, choice)
            case let .firefox(browser):
                return FirefoxBrowserImporter.read(browser, choice, primaryPassword: primaryPassword)
            case .safari:
                return SafariBrowserImporter.read(choice)
            case let .file(url):
                return readFile(url)
            }
        }.value
        return await apply(
            batch,
            sourceName: source.name,
            choice: choice,
            activeContainer: activeContainer,
            modelContext: modelContext,
            historyManager: historyManager
        )
    }

    private nonisolated static func list(_ parts: [String]) -> String {
        switch parts.count {
        case 0: return ""
        case 1: return parts[0]
        case 2: return "\(parts[0]) and \(parts[1])"
        default:
            return parts.dropLast().joined(separator: ", ") + ", and " + parts[parts.count - 1]
        }
    }

    private static func appendChromium(_ browser: ChromiumBrowserImporter.Browser, to sources: inout [Source]) {
        let profiles = ChromiumBrowserImporter.profileNames(of: browser)
        guard profiles.count > 1 else {
            sources.append(Source(kind: .chromium(browser), name: browser.name, bundleID: browser.bundleID))
            return
        }
        for (folder, display) in profiles {
            let named = browser.only(folder, named: display)
            sources.append(Source(
                kind: .chromium(named),
                name: "\(browser.name) (\(display))",
                bundleID: browser.bundleID
            ))
        }
    }

    private nonisolated static func chromiumPreview(_ browser: ChromiumBrowserImporter.Browser) -> String {
        if needsPermission(browser) {
            return "macOS will need your permission to read it"
        }
        let counts = ChromiumBrowserImporter.counts(browser)
        let profiles = ChromiumBrowserImporter.profiles(of: browser)
        return sentence(counts, signIns: SignInCookieImporter.hasAny(chromium: profiles))
    }

    private nonisolated static func firefoxPreview(_ browser: FirefoxBrowserImporter.Browser) -> String {
        let counts = FirefoxBrowserImporter.counts(browser)
        return sentence(
            counts,
            signIns: SignInCookieImporter.hasAny(firefox: FirefoxBrowserImporter.profiles(of: browser))
        )
    }

    private nonisolated static func needsPermission(_ browser: ChromiumBrowserImporter.Browser) -> Bool {
        let files = ChromiumBrowserImporter.profiles(of: browser).flatMap { profile in
            ["Login Data", "Bookmarks", "History"].map { profile.appendingPathComponent($0) }
        }
        return files
            .contains {
                FileManager.default.fileExists(atPath: $0.path) && !FileManager.default.isReadableFile(atPath: $0.path)
            }
    }

    private nonisolated static func sentence(
        _ counts: (passwords: Int, bookmarks: Int, history: Int),
        signIns: Bool
    ) -> String {
        var parts: [String] = []
        if counts.passwords > 0 {
            parts.append("\(counts.passwords) passwords")
        }
        if counts.bookmarks > 0 {
            parts.append("\(counts.bookmarks) bookmarks")
        }
        if counts.history > 0 {
            parts.append("history")
        }
        if signIns {
            parts.append("sign-ins")
        }
        guard !parts.isEmpty else { return "Nothing to bring over" }
        let line = parts.joined(separator: ", ")
        return line.prefix(1).uppercased() + line.dropFirst()
    }

    private nonisolated static func readFile(_ url: URL) -> BrowserImportBatch {
        if url.pathExtension.lowercased() == "zip" {
            return SafariBrowserImporter.readExport(url)
        }
        switch CSVPasswordImporter.read(url) {
        case let .success((_, batch)):
            return batch
        case .failure:
            var batch = BrowserImportBatch()
            batch.problems.append(BrowserImportProblem(
                message: "\(url.lastPathComponent) isn’t a password export NF Browser recognizes. Export a CSV from your password manager or browser and choose it.",
                fix: .none
            ))
            return batch
        }
    }
}
