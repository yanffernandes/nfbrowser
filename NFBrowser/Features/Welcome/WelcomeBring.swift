import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct WelcomeBringView: View {
    @ObservedObject var gate: WelcomeGate
    let tabManager: TabManager
    let historyManager: HistoryManager
    let window: NSWindow?
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            browserList
            if showsSignIns {
                signInsRow
            }
            if showsPrimaryPassword {
                SecureField("Firefox primary password", text: $gate.primaryPassword)
                    .textFieldStyle(.roundedBorder)
            }
            if showsFileLink {
                Button("Import a password file…") { gate.isChoosingFile = true }
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.accent)
                    .disabled(gate.isImporting)
            }
            if let progress = gate.progress {
                progressRow(progress)
            }
            if let hint = problemHint {
                Text(hint)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .task { await WelcomeImport.load(gate) }
        .fileImporter(
            isPresented: $gate.isChoosingFile,
            allowedContentTypes: [.commaSeparatedText, .zip, .html],
            allowsMultipleSelection: false
        ) { result in
            guard case let .success(urls) = result, let url = urls.first else { return }
            _ = url.startAccessingSecurityScopedResource()
            Task {
                await WelcomeImport.importFile(
                    url,
                    gate: gate,
                    tabManager: tabManager,
                    history: historyManager,
                    window: window
                )
            }
        }
    }

    private var browserList: some View {
        ScrollView {
            VStack(spacing: 2) {
                if gate.sourcesLoaded, gate.rows.isEmpty {
                    Text("No other browsers with something to bring were found on this Mac.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                }
                ForEach(gate.rows) { row in
                    WelcomeBringRowView(row: row, window: window) {
                        guard !gate.isImporting else { return }
                        gate.toggleRow(row.id)
                    } retry: {
                        Task {
                            await WelcomeImport.retry(
                                row.id,
                                gate: gate,
                                tabManager: tabManager,
                                history: historyManager,
                                window: window
                            )
                        }
                    }
                }
            }
        }
        .frame(maxHeight: 300)
    }

    private var showsSignIns: Bool {
        guard !gate.isImporting else { return false }
        return gate.rows.contains { $0.chosen && !$0.isDone && $0.source.offersSignIns }
    }

    private var showsPrimaryPassword: Bool {
        gate.rows.contains { row in
            guard WelcomeImport.isFirefox(row.source), row.chosen else { return false }
            if !row.isDone {
                return true
            }
            return row.summary?.problems.contains { $0.fix == .primaryPassword } == true
        }
    }

    private var showsFileLink: Bool {
        gate.showPasswordFile || (gate.sourcesLoaded && gate.rows.isEmpty)
    }

    private var signInsRow: some View {
        Toggle(isOn: $gate.signIns) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Stay signed in to your sites")
                Text("Brings over your sign-ins from this Mac. Nothing leaves it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .toggleStyle(.checkbox)
    }

    private var problemHint: String? {
        guard !gate.isImporting else { return nil }
        let done = gate.rows.compactMap(\.summary)
        guard done.contains(where: { !$0.problems.isEmpty }) else { return nil }
        return done.contains(where: \.broughtAny)
            ? "Not everything came over yet."
            : "Nothing came over yet."
    }

    private func progressRow(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(message).font(.callout)
            }
            Text(importingHint)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var importingHint: String {
        if gate.signIns {
            return "macOS will ask for your Mac’s password once. Type it, then click Always Allow."
        }
        return "macOS will ask for your Mac’s password to open your passwords. Type it, then click Always Allow."
    }
}

private struct WelcomeBringRowView: View {
    let row: WelcomeBringRow
    let window: NSWindow?
    let toggle: () -> Void
    let retry: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button(action: toggle) {
                HStack(spacing: 10) {
                    Image(nsImage: row.source.icon)
                        .resizable()
                        .frame(width: 28, height: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.source.name)
                            .font(.body)
                            .foregroundStyle(theme.foreground)
                        Text(row.statusLine)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: row.chosen ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(row.chosen ? theme.accent : Color.secondary.opacity(0.55))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(row.isDone)
            problems
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder private var problems: some View {
        if let summary = row.summary {
            ForEach(summary.problems) { problem in
                VStack(alignment: .leading, spacing: 4) {
                    Text(problem.message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    fixButton(problem.fix)
                }
                .padding(.leading, 38)
            }
        }
    }

    @ViewBuilder private func fixButton(_ fix: BrowserImportProblem.Fix) -> some View {
        switch fix {
        case .retry:
            Button("Try Again", action: retry).controlSize(.small)
        case .fullDiskAccess:
            Button("Allow Access…") { WelcomeImport.allow(row.source, window: window) }
                .controlSize(.small)
        case .primaryPassword, .chooseFile, .none:
            EmptyView()
        }
    }
}

/// Passwords, bookmarks and history always come over. Sign-ins are the only choice,
/// because those cookies open the person's accounts.
@MainActor
enum WelcomeImport {
    static func load(_ gate: WelcomeGate) async {
        guard !gate.sourcesLoaded else { return }
        gate.sourcesLoaded = true
        let found = BrowserImportCoordinator.detectedSources()
        let suggested = BrowserImportCoordinator.suggested(found)
        let leading = found.filter { suggested.contains($0.id) }
        let rest = found.filter { !suggested.contains($0.id) }
        gate.rows = (leading + rest).map { source in
            WelcomeBringRow(
                source: source,
                chosen: suggested.contains(source.id),
                preview: nil,
                summary: nil,
                note: nil
            )
        }
        await fillPreviews(gate)
    }

    static func advance(
        gate: WelcomeGate,
        tabManager: TabManager,
        history: HistoryManager,
        window: NSWindow?
    ) async {
        let pending = gate.rows.filter { $0.chosen && !$0.isDone }.map(\.id)
        guard !pending.isEmpty else {
            gate.go(.sites)
            return
        }
        await run(pending, gate: gate, tabManager: tabManager, history: history, window: window)
    }

    static func retry(
        _ id: String,
        gate: WelcomeGate,
        tabManager: TabManager,
        history: HistoryManager,
        window: NSWindow?
    ) async {
        guard gate.progress == nil else { return }
        gate.updateRow(id) { row in
            row.summary = nil
            row.note = nil
        }
        await run([id], gate: gate, tabManager: tabManager, history: history, window: window)
    }

    static func importFile(
        _ url: URL,
        gate: WelcomeGate,
        tabManager: TabManager,
        history: HistoryManager,
        window: NSWindow?
    ) async {
        guard gate.progress == nil else { return }
        let source = BrowserImportCoordinator.fileSource(url)
        gate.rows.removeAll { $0.id == source.id }
        gate.rows.append(WelcomeBringRow(source: source, chosen: true, preview: nil, summary: nil, note: nil))
        await run([source.id], gate: gate, tabManager: tabManager, history: history, window: window)
    }

    static func allow(_ source: BrowserImportCoordinator.Source, window: NSWindow?) {
        guard let folder = folder(for: source) else {
            openFilesAndFolders()
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Allow"
        panel.directoryURL = folder
        panel.message = "Click Allow to let NF Browser read \(source.name). Nothing there changes."
        guard let window else {
            panel.runModal()
            return
        }
        panel.beginSheetModal(for: window) { _ in }
    }

    static func isFirefox(_ source: BrowserImportCoordinator.Source) -> Bool {
        if case .firefox = source.kind {
            return true
        }
        return false
    }

    private static func run(
        _ ids: [String],
        gate: WelcomeGate,
        tabManager: TabManager,
        history: HistoryManager,
        window: NSWindow?
    ) async {
        guard gate.progress == nil else { return }
        gate.progress = "Reading…"
        for id in ids {
            await runOne(id, gate: gate, tabManager: tabManager, history: history, window: window)
        }
        gate.progress = nil
    }

    private static func runOne(
        _ id: String,
        gate: WelcomeGate,
        tabManager: TabManager,
        history: HistoryManager,
        window: NSWindow?
    ) async {
        guard let row = gate.rows.first(where: { $0.id == id }) else { return }
        if isArc(row.source) {
            let host = window ?? NSApp.keyWindow
            NotificationCenter.default.post(name: .importArcData, object: host, userInfo: ["choice": choice(gate)])
            gate.updateRow(id) { item in
                item.note = "Arc’s spaces, pins and favorites are coming over."
                item.summary = BrowserImportCoordinator.Summary(source: row.source.name)
            }
            return
        }
        gate.progress = "Reading \(row.source.name)…"
        let summary = await BrowserImportCoordinator.run(
            row.source,
            choice(gate),
            primaryPassword: gate.primaryPassword,
            activeContainer: tabManager.activeContainer,
            modelContext: tabManager.modelContext,
            historyManager: history
        )
        gate.updateRow(id) { item in
            item.summary = summary
        }
        if isSafari(row.source) || summary.problems.contains(where: { $0.fix == .chooseFile }) {
            gate.showPasswordFile = true
        }
    }

    private static func fillPreviews(_ gate: WelcomeGate) async {
        let sources = gate.rows.map(\.source)
        await withTaskGroup(of: (String, String).self) { group in
            for source in sources {
                group.addTask { await (source.id, BrowserImportCoordinator.preview(source)) }
            }
            for await (id, line) in group {
                gate.updateRow(id) { $0.preview = line }
            }
        }
    }

    private static func choice(_ gate: WelcomeGate) -> ChromiumBrowserImporter.Choice {
        var choice: ChromiumBrowserImporter.Choice = [.passwords, .bookmarks, .history]
        if gate.signIns {
            choice.insert(.cookies)
        }
        return choice
    }

    private static func isArc(_ source: BrowserImportCoordinator.Source) -> Bool {
        if case .arc = source.kind {
            return true
        }
        return false
    }

    private static func isSafari(_ source: BrowserImportCoordinator.Source) -> Bool {
        if case .safari = source.kind {
            return true
        }
        return false
    }

    private static func folder(for source: BrowserImportCoordinator.Source) -> URL? {
        switch source.kind {
        case let .chromium(browser):
            return ChromiumBrowserImporter.rootURL(of: browser)
        case .safari:
            let home = FileManager.default.homeDirectoryForCurrentUser
            return home.appendingPathComponent("Library/Safari", isDirectory: true)
        default:
            return nil
        }
    }

    private static func openFilesAndFolders() {
        let pane = "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders"
        guard let url = URL(string: pane) else { return }
        NSWorkspace.shared.open(url)
    }
}
