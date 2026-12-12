import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Presents the import sheet for the window that asked for it.
struct BrowserImportHost: View {
    let tabManager: TabManager
    let historyManager: HistoryManager
    let window: NSWindow?

    @State private var isPresented = false

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .onReceive(NotificationCenter.default.publisher(for: .importBrowserData)) { notification in
                guard let window, let source = notification.object as? NSWindow, source === window else { return }
                isPresented = true
            }
            .sheet(isPresented: $isPresented) {
                BrowserImportSheet(
                    tabManager: tabManager,
                    historyManager: historyManager,
                    window: window
                )
            }
    }
}

struct BrowserImportSheet: View {
    let tabManager: TabManager
    let historyManager: HistoryManager
    let window: NSWindow?

    @Environment(\.dismiss) private var dismiss
    @State private var sources: [BrowserImportCoordinator.Source] = []
    @State private var previews: [String: String] = [:]
    @State private var selected: Set<String> = []
    @State private var passwords = true
    @State private var bookmarks = true
    @State private var history = true
    @State private var signIns = true
    @State private var primaryPassword = ""
    @State private var progress: String?
    @State private var summaries: [BrowserImportCoordinator.Summary] = []
    @State private var isChoosingFile = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            sourceList
            if summaries.isEmpty {
                choices
            }
            if showsPrimaryPassword {
                primaryPasswordField
            }
            if let progress {
                progressRow(progress)
            }
            if !summaries.isEmpty {
                results
            }
            buttons
        }
        .padding(20)
        .frame(width: 520)
        .task { await loadSources() }
        .fileImporter(
            isPresented: $isChoosingFile,
            allowedContentTypes: [.commaSeparatedText, .zip, .html],
            allowsMultipleSelection: false
        ) { result in
            guard case let .success(urls) = result, let url = urls.first else { return }
            _ = url.startAccessingSecurityScopedResource()
            let source = BrowserImportCoordinator.fileSource(url)
            sources.removeAll { $0.id == source.id }
            sources.append(source)
            selected.insert(source.id)
            previews[source.id] = "A passwords file or a Safari export"
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Import from another browser")
                .font(.title2.weight(.semibold))
            Text(
                "Arc keeps its spaces. Bookmarks from the others are pinned in a space of their own. Passwords, history and sign-ins go into the space you have open."
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var sourceList: some View {
        ScrollView {
            VStack(spacing: 2) {
                if sources.isEmpty {
                    Text("No other browsers were found. You can still choose a passwords file or a Safari export.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                }
                ForEach(sources) { source in
                    sourceRow(source)
                }
            }
        }
        .frame(maxHeight: 280)
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Bring over")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            HStack(spacing: 16) {
                Toggle("Passwords", isOn: $passwords)
                Toggle("Bookmarks", isOn: $bookmarks)
                Toggle("History", isOn: $history)
                Toggle("Sign-ins", isOn: $signIns)
            }
            .toggleStyle(.checkbox)
            .font(.callout)
        }
    }

    private var primaryPasswordField: some View {
        SecureField("Firefox primary password", text: $primaryPassword)
            .textFieldStyle(.roundedBorder)
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(summaries.enumerated()), id: \.offset) { _, summary in
                VStack(alignment: .leading, spacing: 4) {
                    Text(summary.sentence)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(summary.problems) { problem in
                        Text(problem.message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private var buttons: some View {
        HStack {
            Button("Choose a File…") { isChoosingFile = true }
                .disabled(progress != nil)
            Spacer()
            Button(summaries.isEmpty ? "Cancel" : "Done") { dismiss() }
                .keyboardShortcut(.cancelAction)
            if summaries.isEmpty {
                Button("Import") { Task { await runImport() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selected.isEmpty || progress != nil || !bringsAnything)
            }
        }
    }

    private var showsPrimaryPassword: Bool {
        sources.contains { source in
            guard selected.contains(source.id) else { return false }
            if case .firefox = source.kind {
                return true
            }
            return false
        }
    }

    private var bringsAnything: Bool {
        passwords || bookmarks || history || signIns || selectsArc
    }

    private var selectsArc: Bool {
        sources.contains { selected.contains($0.id) && isArc($0) }
    }

    private func sourceRow(_ source: BrowserImportCoordinator.Source) -> some View {
        Toggle(isOn: binding(source)) {
            HStack(spacing: 10) {
                Image(nsImage: source.icon)
                    .resizable()
                    .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(source.name)
                        .font(.body)
                    Text(previews[source.id] ?? "Looking…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
        }
        .toggleStyle(.checkbox)
        .padding(.vertical, 4)
    }

    private func progressRow(_ message: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(message).font(.callout)
        }
    }

    private func binding(_ source: BrowserImportCoordinator.Source) -> Binding<Bool> {
        Binding(
            get: { selected.contains(source.id) },
            set: { isOn in
                if isOn {
                    selected.insert(source.id)
                } else {
                    selected.remove(source.id)
                }
            }
        )
    }

    private func loadSources() async {
        let found = BrowserImportCoordinator.detectedSources()
        sources = found
        selected = BrowserImportCoordinator.suggested(found)
        await withTaskGroup(of: (String, String).self) { group in
            for source in found {
                group.addTask { await (source.id, BrowserImportCoordinator.preview(source)) }
            }
            for await (id, line) in group {
                previews[id] = line
            }
        }
    }

    private func runImport() async {
        let chosen = sources.filter { selected.contains($0.id) }
        if chosen.contains(where: isArc) {
            NotificationCenter.default.post(name: .importArcData, object: window)
        }
        let others = chosen.filter { !isArc($0) }
        guard !others.isEmpty else {
            dismiss()
            return
        }
        var choice: ChromiumBrowserImporter.Choice = []
        if passwords {
            choice.insert(.passwords)
        }
        if bookmarks {
            choice.insert(.bookmarks)
        }
        if history {
            choice.insert(.history)
        }
        if signIns {
            choice.insert(.cookies)
        }
        var finished: [BrowserImportCoordinator.Summary] = []
        for source in others {
            progress = "Reading \(source.name)…"
            let summary = await BrowserImportCoordinator.run(
                source,
                choice,
                primaryPassword: primaryPassword,
                activeContainer: tabManager.activeContainer,
                modelContext: tabManager.modelContext,
                historyManager: historyManager
            )
            finished.append(summary)
        }
        progress = nil
        summaries = finished
    }

    private func isArc(_ source: BrowserImportCoordinator.Source) -> Bool {
        if case .arc = source.kind {
            return true
        }
        return false
    }
}
