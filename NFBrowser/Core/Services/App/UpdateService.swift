import Foundation
import SwiftUI

enum UpdatePhase: Equatable {
    case idle, checking, current, unpublished, manual(String)
    case available, downloading(Int?), preparing(Int?), ready, restarting
    case failed(String)

    var isBusy: Bool {
        switch self {
        case .checking, .available, .manual, .downloading, .preparing, .ready, .restarting: true
        default: false
        }
    }

    var canMinimize: Bool {
        switch self {
        case .downloading, .preparing, .ready: true
        default: false
        }
    }
}

/// A single session serves all browser and settings windows. Only the card and
/// the update settings observe progress, so it never invalidates the tab tree.
@MainActor
final class UpdateService: ObservableObject {
    static let shared = UpdateService()
    static let interval: TimeInterval = 12 * 60 * 60
    private static let lastCheckKey = "updates.lastSuccessfulCheck"
    private static let lastAttemptKey = "updates.lastAttempt"

    @Published private(set) var phase = UpdatePhase.idle
    @Published private(set) var release: BrowserUpdate?
    @Published private(set) var isMinimized = false
    @Published private(set) var lastCheck: Date?
    @Published private(set) var restartWarning: String?
    @Published private(set) var userInitiated = false

    let channel: UpdateChannel
    private let defaults: UserDefaults
    private let probe: () async throws -> Bool
    private let manualReleasePage: (() async throws -> URL)?
    private let prepareForRestart: @MainActor () throws -> Void
    private let sparkle = SparkleUpdateSession()
    private var checkTask: Task<Void, Never>?
    private var hideTask: Task<Void, Never>?
    private var accept: (() -> Void)?
    private var decline: (() -> Void)?
    private var restartRequestedAt: Date?

    func shouldShowCard(inPrivateWindow: Bool) -> Bool {
        guard phase != .idle else { return false }
        return userInitiated || (!inPrivateWindow && phase != .checking)
    }

    init(
        defaults: UserDefaults = .standard,
        channel: UpdateChannel = .current,
        probe: (() async throws -> Bool)? = nil,
        manualReleasePage: (() async throws -> URL)? = nil,
        prepareForRestart: @escaping @MainActor () throws
            -> Void = { try BrowserWindowRegistry.shared.prepareForUpdate() }
    ) {
        self.channel = channel
        self.defaults = defaults
        self.probe = probe ?? { try await channel.hasPublishedFeed() }
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String
        if let key, Data(base64Encoded: key)?.count == 32 {
            self.manualReleasePage = manualReleasePage
        } else {
            self.manualReleasePage = manualReleasePage ?? UpdateChannel.latestReleasePage
        }
        self.prepareForRestart = prepareForRestart
        lastCheck = defaults.object(forKey: Self.lastCheckKey) as? Date
    }

    func checkForUpdates(inBackground: Bool = false) {
        guard !phase.isBusy else {
            if !inBackground {
                userInitiated = true
                isMinimized = false
            }
            return
        }
        if inBackground, let last = defaults.object(forKey: Self.lastAttemptKey) as? Date,
           (0 ..< Self.interval).contains(-last.timeIntervalSinceNow)
        {
            return
        }
        defaults.set(Date(), forKey: Self.lastAttemptKey)
        reset()
        userInitiated = !inBackground
        phase = .checking
        checkTask = Task { [weak self, probe] in
            guard !Task.isCancelled else { return }
            do {
                let published = try await probe()
                guard !Task.isCancelled, let self else { return }
                guard published else { return finish(.unpublished) }
                try await checkPublishedRelease()
            } catch {
                guard !Task.isCancelled else { return }
                self?.fail("Couldn’t reach the update service. Check your connection and try again.")
            }
        }
    }

    private func checkPublishedRelease() async throws {
        if let manualReleasePage {
            let page = try await manualReleasePage()
            try Task.checkCancellation()
            checkTask = nil
            return showManualRelease(at: page)
        }
        checkTask = nil
        do {
            try sparkle.startCheck(for: self)
        } catch {
            fail(SparkleUpdateDriver.message(for: error as NSError))
        }
    }

    func cancelCheck(using cancel: @escaping () -> Void) {
        decline = cancel
    }

    private func showManualRelease(at page: URL) {
        guard let version = UpdateChannel.stableVersion(at: page),
              let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              UpdateChannel.validVersion(installed)
        else { return fail("Couldn’t confirm the latest NF Browser release on GitHub.") }
        guard installed.compare(version, options: .numeric) == .orderedAscending else { return finish(.current) }
        recordCheck()
        guard !isSnoozed("v" + version) else { return reset() }
        phase = .manual(version)
    }

    private func isSnoozed(_ identifier: String) -> Bool {
        guard !userInitiated, defaults.string(forKey: "updates.snoozedBuild") == identifier,
              let until = defaults.object(forKey: "updates.snoozedUntil") as? Date else { return false }
        return until > Date()
    }

    func present(_ update: BrowserUpdate, ready: Bool, accept: @escaping () -> Void, later: @escaping () -> Void) {
        recordCheck()
        if !ready, isSnoozed(update.build) {
            reset()
            later()
            return
        }
        release = update
        phase = ready ? .ready : .available
        self.accept = accept
        decline = later
    }

    func performAction() {
        guard let action = accept else { return }
        switch phase {
        case .available:
            phase = .downloading(nil)
        case .ready:
            do { try prepareForRestart() } catch {
                restartWarning = error.localizedDescription
                return
            }
            restartWarning = nil
            restartRequestedAt = Date()
            phase = .restarting
        default: return
        }
        userInitiated = true
        clearReplies()
        action()
    }

    func consumeApprovedRestart() -> Bool {
        defer { restartRequestedAt = nil }
        guard phase == .restarting, let requested = restartRequestedAt else { return false }
        return (0 ..< 60).contains(-requested.timeIntervalSinceNow)
    }

    func offerRestartRetry(_ retry: @escaping () -> Void) {
        guard let request = restartRequestedAt else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard let self, phase == .restarting, restartRequestedAt == request else { return }
            restartRequestedAt = nil
            restartWarning = "The browser is still open. Save your work and retry the restart."
            readyToRestart(install: retry, onQuit: {})
        }
    }

    func downloadStarted(cancel: @escaping () -> Void) {
        decline = cancel
        phase = .downloading(nil)
    }

    func progress(_ newPhase: UpdatePhase) {
        guard phase.canMinimize, phase != .ready else { return }
        if case .preparing = newPhase {
            decline = nil
        }
        if phase != newPhase {
            phase = newPhase
        }
    }

    func readyToRestart(install: @escaping () -> Void, onQuit: @escaping () -> Void) {
        accept = install
        decline = onQuit
        isMinimized = false
        phase = .ready
    }

    func minimize(_ minimized: Bool) {
        if phase.canMinimize {
            isMinimized = minimized
        }
    }

    func dismiss() {
        guard phase != .restarting else { return }
        if case .preparing = phase {
            return minimize(true)
        }
        let snoozeID: String? = switch phase {
        case .available: release?.build
        case let .manual(version): "v" + version
        default: nil
        }
        if let snoozeID {
            defaults.set(snoozeID, forKey: "updates.snoozedBuild")
            defaults.set(Date().addingTimeInterval(24 * 60 * 60), forKey: "updates.snoozedUntil")
        }
        let reply = decline
        reset()
        reply?()
    }

    func finish(_ result: UpdatePhase) {
        recordCheck()
        let show = userInitiated
        reset()
        guard show else { return }
        userInitiated = true
        phase = result
        if result == .current || result == .unpublished {
            hideTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { return }
                self?.reset()
            }
        }
    }

    func fail(_ message: String) {
        let show = userInitiated
        reset()
        if show {
            userInitiated = true
            phase = .failed(message)
        }
    }

    /// A new check can already be probing the feed when Sparkle finishes the preceding cycle.
    /// Only hand control to the driver once this check has finished its own probe.
    var awaitingSparkleResult: Bool {
        phase == .checking && checkTask == nil
    }

    func endCycle() {
        // Sparkle dismisses its UI immediately after our acknowledgements.
        // The result of a manual check stays visible for the user to read.
        if phase.isBusy, checkTask == nil {
            reset()
        }
    }

    private func recordCheck() {
        lastCheck = Date()
        defaults.set(lastCheck, forKey: Self.lastCheckKey)
    }

    private func clearReplies() {
        accept = nil
        decline = nil
    }

    private func reset() {
        checkTask?.cancel()
        checkTask = nil
        hideTask?.cancel()
        hideTask = nil
        clearReplies()
        release = nil
        isMinimized = false
        restartWarning = nil
        restartRequestedAt = nil
        userInitiated = false
        phase = .idle
    }
}
