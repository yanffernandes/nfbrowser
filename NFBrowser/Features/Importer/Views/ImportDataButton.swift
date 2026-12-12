import AppKit
import SwiftData
import SwiftUI

@MainActor
private enum ArcImportProgress {
    static var isRunning = false
    static var launchRequestConsumed = false
}

struct ArcImportController: View {
    let tabManager: TabManager
    let historyManager: HistoryManager
    let downloadManager: DownloadManager
    let window: NSWindow?

    @State private var progressMessage: String?

    private static let arcImportPreferenceKey = "Ora.ArcImport.completed.v1"

    typealias Choice = ChromiumBrowserImporter.Choice

    private struct Counts {
        var passwords = 0
        var existingPasswords = 0
        var history = 0
        var websites = 0
        var downloads = 0
        var profiles = 0
        var notes: Set<String> = []
    }

    private func importArc(_ choice: Choice) {
        guard !ArcImportProgress.isRunning else { return }
        ArcImportProgress.isRunning = true
        Task { @MainActor in
            defer {
                ArcImportProgress.isRunning = false
                progressMessage = nil
            }
            do {
                try await importProfiles(choice)
            } catch {
                showAlert(
                    title: "Arc import stopped",
                    message: "Could not finish reading the Arc sidebar or saving the import. " +
                        "Completed batches are safe. Check Arc's data and try again."
                )
            }
        }
    }

    @MainActor
    private func importProfiles(_ choice: Choice) async throws {
        guard let arc = ChromiumBrowserImporter.browsers.first(where: { $0.name == "Arc" }) else { return }
        progressMessage = "Matching Arc spaces…"
        let sidebar = try ArcSidebar.load()
        let merge = try ArcSidebarMerge(sidebar: sidebar, context: tabManager.modelContext)
        try merge.apply(includeTabs: choice.contains(.bookmarks))
        let profiles = ChromiumBrowserImporter.profiles(of: arc)
        var counts = Counts()
        for (index, folder) in profiles.enumerated() {
            progressMessage = "Importing Arc profile \(index + 1) of \(profiles.count)…"
            let name = folder.lastPathComponent
            let browser = arc.only(name, named: name)
            if choice.contains(.history) {
                let records = await Task.detached(priority: .utility) {
                    ArcDownloadHistory.read(at: folder.appendingPathComponent("History"))
                }.value
                counts.downloads += try ArcDownloadHistory.merge(records, in: downloadManager.modelContext)
            }
            let selected = choice.subtracting(.bookmarks)
            guard !selected.isEmpty else { continue }
            let batch = await Task.detached(priority: .userInitiated) {
                ChromiumBrowserImporter.read(browser, selected)
            }.value
            for problem in batch.problems {
                counts.notes.insert(problem.message)
            }
            guard !batch.history.isEmpty || !batch.logins.isEmpty || !batch.cookies.isEmpty else { continue }
            let space = merge.addProfile(name, name: "Arc · \(name)")
            let result = await BrowserImportCoordinator.apply(
                batch,
                sourceName: arc.name,
                choice: selected,
                activeContainer: space,
                modelContext: tabManager.modelContext,
                historyManager: historyManager
            )
            counts.profiles += 1
            counts.passwords += result.passwords
            counts.existingPasswords += result.skippedPasswords
            counts.history += result.history
            counts.websites += result.signedInSites
            counts.notes.formUnion(result.notes)
            counts.notes.formUnion(result.problems.map(\.message))
            await Task.yield()
        }
        try tabManager.modelContext.save()
        downloadManager.refreshRecentDownloads()
        UserDefaults.standard.set(true, forKey: Self.arcImportPreferenceKey)
        progressMessage = nil
        var message = """
        \(merge.importedTabs) tabs and \(merge.importedFolders) folders matched across \(sidebar.spaces.count) Arc spaces.
        \(counts.history) new history entries and \(counts.downloads) new downloads.
        \(counts.passwords) passwords added, \(counts.existingPasswords) already saved.
        Sign-ins imported for \(counts.websites) sites across \(counts.profiles) profiles.
        """
        if merge.skipped > 0 {
            message += "\n\(merge.skipped) unsupported tabs skipped."
        }
        if !counts.notes.isEmpty {
            message += "\n\n" + counts.notes.sorted().joined(separator: "\n")
        }
        message += "\n\nArc profiles stay separate. Some sites may require another sign-in. " +
            "Arc extensions, site storage and browser settings do not transfer."
        showAlert(title: "Arc import complete", message: message)
    }

    private func confirmImport() {
        guard !ArcImportProgress.isRunning else { return }
        let alert = NSAlert()
        alert.messageText = "Import from Arc?"
        alert.informativeText = "Choose what NF Browser may import into matching spaces. " +
            "Existing tabs and passwords are kept. macOS may ask you to approve Keychain access."
        let controls: [(String, Choice)] = [
            ("Spaces, tabs, folders and favorites", .bookmarks),
            ("Browsing history and downloads", .history),
            ("Saved passwords", .passwords),
            ("Website sign-ins", .cookies)
        ]
        let buttons = controls.map { title, _ in
            let button = NSButton(checkboxWithTitle: title, target: nil, action: nil)
            button.state = .on
            return button
        }
        let stack = NSStackView(views: buttons)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.frame.size = stack.fittingSize
        alert.accessoryView = stack
        alert.addButton(withTitle: "Import")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        var choice: Choice = []
        for (button, control) in zip(buttons, controls) where button.state == .on {
            choice.insert(control.1)
        }
        if !choice.isEmpty {
            importArc(choice)
        }
    }

    private func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    var body: some View {
        ZStack(alignment: .top) {
            if let progressMessage {
                HStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.small)
                    Text(progressMessage)
                        .font(.callout)
                        .lineLimit(1)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                .padding(.top, 16)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
        .onReceive(NotificationCenter.default.publisher(for: .importArcData)) { notification in
            guard let window,
                  let sourceWindow = notification.object as? NSWindow,
                  sourceWindow === window
            else {
                return
            }
            if let selected = notification.userInfo?["choice"] as? Choice {
                importArc(selected)
            } else {
                confirmImport()
            }
        }
        .onAppear {
            #if DEBUG
                guard !ArcImportProgress.launchRequestConsumed,
                      ProcessInfo.processInfo.arguments.contains("--import-arc")
                else {
                    return
                }
                ArcImportProgress.launchRequestConsumed = true
                confirmImport()
            #endif
        }
    }
}

struct ImportDataButton: View {
    var body: some View {
        Button("Import from Another Browser…") {
            guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
            NotificationCenter.default.post(name: .importBrowserData, object: window)
        }
    }
}
