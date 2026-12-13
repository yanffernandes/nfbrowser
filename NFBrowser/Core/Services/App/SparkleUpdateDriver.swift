import Foundation
import Sparkle

/// The updater retains its user driver. Keep the engine outside its callbacks
/// so both can be released with the service after a session finishes.
@MainActor
final class SparkleUpdateSession {
    private var updater: SPUUpdater?
    private var driver: SparkleUpdateDriver?

    func startCheck(for service: UpdateService) throws {
        if updater == nil {
            let driver = SparkleUpdateDriver(service: service)
            let engine = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: driver)
            // Scheduling is scoped to active non-private browser windows.
            engine.automaticallyChecksForUpdates = false
            engine.automaticallyDownloadsUpdates = false
            engine.sendsSystemProfile = false
            try engine.start()
            self.driver = driver
            updater = engine
        }
        guard let updater, !updater.sessionInProgress else {
            service.fail("An update check is already finishing. Try again in a moment.")
            return
        }
        if service.userInitiated {
            updater.checkForUpdates()
        } else {
            updater.checkForUpdatesInBackground()
        }
    }
}

/// Sparkle can finish a cycle after the owner goes away. Acknowledge late
/// callbacks and decline any pending action without starting an installation.
@MainActor
final class SparkleUpdateDriver: NSObject, SPUUpdaterDelegate, SPUUserDriver {
    private weak var service: UpdateService?
    private var expected: UInt64 = 0
    private var received: UInt64 = 0

    init(service: UpdateService) {
        self.service = service
    }

    func feedURLString(for updater: SPUUpdater) -> String? {
        service?.channel.feed.absoluteString
    }

    func updaterShouldPromptForPermissionToCheck(forUpdates updater: SPUUpdater) -> Bool {
        false
    }

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: false, sendSystemProfile: false))
    }

    func updater(
        _ updater: SPUUpdater, shouldProceedWithUpdate item: SUAppcastItem, updateCheck: SPUUpdateCheck
    ) throws {
        guard isAllowed(item) else {
            throw NSError(domain: SUSparkleErrorDomain, code: Int(SUError.validationError.rawValue))
        }
    }

    private func isAllowed(_ item: SUAppcastItem) -> Bool {
        guard let service, item.signingValidationStatus == .succeeded, item.channel == nil,
              item.installationType == "application", !item.isInformationOnlyUpdate, !item.isDeltaUpdate,
              let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        else { return false }
        return service.channel.accepts(
            version: item.displayVersionString,
            build: item.versionString,
            currentBuild: current,
            file: item.fileURL
        )
    }

    func updater(_ updater: SPUUpdater, shouldDownloadReleaseNotesForUpdate updateItem: SUAppcastItem) -> Bool {
        false
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        guard let service else { return cancellation() }
        service.cancelCheck(using: cancellation)
    }

    func showUpdateFound(
        with item: SUAppcastItem,
        state: SPUUserUpdateState,
        reply: @escaping (SPUUserUpdateChoice) -> Void
    ) {
        guard let service else { return reply(.dismiss) }
        guard isAllowed(item) else {
            service.fail("This package is not a verified NF Browser release.")
            reply(.dismiss)
            return
        }
        var summary: String?
        if let text = item.itemDescription?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty, !text.contains("<")
        {
            summary = String(text.prefix(240))
        }
        let release = BrowserUpdate(
            version: item.displayVersionString, build: item.versionString, bytes: item.contentLength, summary: summary
        )
        service.present(
            release,
            ready: state.stage == .installing,
            accept: { reply(.install) },
            later: { reply(.dismiss) }
        )
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        service?.finish(.current)
        acknowledgement()
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        service?.fail(Self.message(for: error as NSError))
        acknowledgement()
    }

    static func message(for error: NSError) -> String {
        // Sparkle wraps the pre-extraction signature error in an archive error.
        var cause: NSError? = error
        for _ in 0 ..< 6 {
            guard let current = cause else { break }
            if current.domain == SUSparkleErrorDomain {
                switch SUError(rawValue: OSStatus(clamping: current.code)) {
                case .signatureError, .appcastParseError, .validationError, .downgradeError, .notValidUpdateError:
                    return "Verification failed. NF Browser stopped the update."
                default: break
                }
            }
            cause = current.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        guard error.domain == SUSparkleErrorDomain else { return "Couldn’t complete the update. Try again." }
        switch SUError(rawValue: OSStatus(clamping: error.code)) {
        case .runningFromDiskImageError, .runningTranslocated:
            return "Move NF Browser to Applications, then check again."
        case .downloadError:
            return "Couldn’t download the update. Check your connection and try again."
        default:
            return "Couldn’t complete the update. Try again or visit Releases."
        }
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        guard let service else { return cancellation() }
        received = 0
        expected = service.release?.bytes ?? 0
        service.downloadStarted(cancel: cancellation)
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        expected = expectedContentLength
        received = 0
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        received += min(length, UInt64.max - received)
        guard expected > 0 else { return }
        let ratio = min(Double(received) / Double(expected), 1)
        service?.progress(.downloading(Int(100 * ratio)))
    }

    func showDownloadDidStartExtractingUpdate() {
        service?.progress(.preparing(nil))
    }

    func showExtractionReceivedProgress(_ progress: Double) {
        guard progress.isFinite else { return }
        service?.progress(.preparing(Int(100 * max(0, min(1, progress)))))
    }

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard let service else { return reply(.dismiss) }
        service.readyToRestart(install: { reply(.install) }, onQuit: { reply(.dismiss) })
    }

    func showInstallingUpdate(
        withApplicationTerminated applicationTerminated: Bool,
        retryTerminatingApplication: @escaping () -> Void
    ) {
        guard !applicationTerminated else { return }
        service?.offerRestartRetry(retryTerminatingApplication)
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        service?.finish(.current)
        acknowledgement()
    }

    func dismissUpdateInstallation() {
        service?.endCycle()
    }

    func showUpdateInFocus() {
        service?.minimize(false)
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        // Background checks may complete without showing the user driver.
        guard let service, service.awaitingSparkleResult else { return }
        if let error = error as NSError?, error.code != SUError.noUpdateError.rawValue {
            service.fail(Self.message(for: error))
        } else {
            service.finish(.current)
        }
    }
}
