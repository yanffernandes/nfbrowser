import SwiftUI

/// Shows the welcome until the person finishes it, including on a browser that already has tabs,
/// so it can be opened and tried. File → Welcome… calls `present()` again.
@MainActor
final class WelcomeGate: ObservableObject {
    static let shared = WelcomeGate()
    static let finishedKey = "NFBrowserWelcomeFinished"

    @Published var isPresented: Bool
    @Published var step: WelcomeStep = .hello
    @Published var forward = true
    @Published var rows: [WelcomeBringRow] = []
    @Published var sourcesLoaded = false
    @Published var signIns = true
    @Published var primaryPassword = ""
    @Published var progress: String?
    @Published var showPasswordFile = false
    @Published var offeredSites: [WelcomeSite] = []
    @Published var pickedSites: Set<String> = []
    @Published var sitesPrepared = false
    @Published var blockAds = true
    @Published var makeDefault = true
    @Published var isChoosingFile = false

    private var lastPrimary = Date.distantPast

    var isImporting: Bool {
        progress != nil
    }

    var hasPendingImport: Bool {
        rows.contains { $0.chosen && !$0.isDone }
    }

    var primaryTitle: String {
        switch step {
        case .hello:
            return "Get Started"
        case .bring:
            if isImporting {
                return "Importing…"
            }
            if !sourcesLoaded || hasPendingImport {
                return "Import"
            }
            return "Continue"
        case .ready:
            return "Start Browsing"
        case .sites, .ads:
            return "Continue"
        }
    }

    var primaryEnabled: Bool {
        if isImporting {
            return false
        }
        if step == .bring, !sourcesLoaded {
            return false
        }
        return true
    }

    private init() {
        isPresented = !UserDefaults.standard.bool(forKey: Self.finishedKey)
    }

    func present() {
        if !isPresented {
            reset()
        }
        isPresented = true
    }

    func finish() {
        UserDefaults.standard.set(true, forKey: Self.finishedKey)
        isPresented = false
    }

    func claimPrimary() -> Bool {
        guard primaryEnabled else { return false }
        let now = Date()
        guard now.timeIntervalSince(lastPrimary) > 0.28 else { return false }
        lastPrimary = now
        return true
    }

    func go(_ next: WelcomeStep) {
        forward = next.rawValue >= step.rawValue
        step = next
    }

    func back() {
        guard !isImporting, let previous = WelcomeStep(rawValue: step.rawValue - 1) else { return }
        go(previous)
    }

    /// Skip leaves that step undone: no import, no pins, no change to ad blocking.
    func skip() {
        guard step.showsSkip, !isImporting, let next = WelcomeStep(rawValue: step.rawValue + 1) else { return }
        go(next)
    }

    func toggleSite(_ id: String) {
        var next = pickedSites
        if next.contains(id) {
            next.remove(id)
        } else {
            next.insert(id)
        }
        pickedSites = next
    }

    func toggleRow(_ id: String) {
        updateRow(id) { row in
            guard row.summary == nil else { return }
            row.chosen.toggle()
        }
    }

    func updateRow(_ id: String, _ change: (inout WelcomeBringRow) -> Void) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        var next = rows
        change(&next[index])
        rows = next
    }

    private func reset() {
        step = .hello
        forward = true
        rows = []
        sourcesLoaded = false
        signIns = true
        primaryPassword = ""
        progress = nil
        showPasswordFile = false
        offeredSites = []
        pickedSites = []
        sitesPrepared = false
        blockAds = true
        makeDefault = true
        isChoosingFile = false
    }
}

enum WelcomeStep: Int, CaseIterable, Hashable {
    case hello
    case bring
    case sites
    case ads
    case ready

    static let progress: [WelcomeStep] = [.bring, .sites, .ads, .ready]

    var showsSkip: Bool {
        self != .hello && self != .ready
    }

    var title: String {
        switch self {
        case .hello: return ""
        case .bring: return "Bring your stuff over"
        case .sites: return "Pin the sites you use"
        case .ads: return "Block ads?"
        case .ready: return "Make NF Browser your default browser?"
        }
    }

    var message: String {
        switch self {
        case .hello: return ""
        case .bring: return "Passwords, bookmarks and history. Your old browser stays as it is."
        case .sites: return "Each one stays at the top of your sidebar."
        case .ads: return "NF Browser has a blocker built in. Pages load faster, with fewer trackers."
        case .ready: return "Links from Mail, Messages and other apps will open here."
        }
    }
}

struct WelcomeBringRow: Identifiable {
    let source: BrowserImportCoordinator.Source
    var chosen: Bool
    var preview: String?
    var summary: BrowserImportCoordinator.Summary?
    var note: String?

    var id: String {
        source.id
    }

    var isDone: Bool {
        summary != nil
    }

    var statusLine: String {
        if let note, !note.isEmpty {
            return note
        }
        if let summary {
            return summary.sentence
        }
        return preview ?? "Looking…"
    }
}
