import Foundation

/// Weak references let closed windows go away without retaining their pages.
@MainActor
final class UpdateSession {
    private weak var tabs: TabManager?
    private weak var agent: BrowserAgentTerminalManager?
    private let isPrivate: Bool

    init(tabs: TabManager, agent: BrowserAgentTerminalManager, isPrivate: Bool) {
        self.tabs = tabs
        self.agent = agent
        self.isPrivate = isPrivate
    }

    func prepare() throws {
        guard let tabs else { return }
        if WelcomeGate.shared.isImporting {
            throw RestartBlock.importing
        }
        if !tabs.deletingSpaceIDs.isEmpty {
            throw RestartBlock.deletion
        }
        if tabs.downloadManager?.hasInFlightDownloads == true {
            throw RestartBlock.download
        }
        if agent?.isStarting == true || agent?.isProcessRunning == true {
            throw RestartBlock.terminal
        }
        if isPrivate {
            throw RestartBlock.privateWindow
        }
        guard let capturing = try? tabs.hasMediaCapture() else { throw RestartBlock.save }
        if capturing {
            throw RestartBlock.capture
        }
        do {
            try tabs.saveForRestart()
        } catch {
            throw RestartBlock.save
        }
    }

    enum RestartBlock: LocalizedError {
        case deletion, download, terminal, privateWindow, save, importing, capture

        var errorDescription: String? {
            switch self {
            case .importing: "Wait for the browser import to finish before restarting."
            case .deletion: "Wait for the space to finish deleting before restarting."
            case .download: "Wait for active downloads to finish, then restart."
            case .terminal: "An agent terminal is running. End its session before restarting."
            case .capture: "A tab is using the camera or microphone. Finish your call before restarting."
            case .privateWindow: "Private tabs won’t reopen. Close your private windows before restarting."
            case .save: "Couldn’t save your tabs. Check your disk space and try again."
            }
        }
    }
}
