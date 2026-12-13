import AppKit
@testable import NFBrowser
import SwiftData
import SwiftUI
import Testing

@MainActor
struct UpdateServiceTests {
    private let sample = BrowserUpdate(version: "1.2.3", build: "203", bytes: 145_000_000, summary: "Faster spaces")

    private func store() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "org.nflab.tests.\(UUID().uuidString)"))
    }

    private func settle(_ service: UpdateService) async throws {
        for _ in 0 ..< 100 where service.phase == .checking {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(service.phase != .checking)
    }

    @Test func recognizesOnlyNewerStableNFReleases() {
        let channel = UpdateChannel.stable
        let expected = "https://github.com/yanffernandes/nfbrowser/releases/download/v1.2.3/NFBrowser-1.2.3.dmg"
        func accepts(_ value: String, build: String = "203", version: String = "1.2.3") -> Bool {
            channel.accepts(version: version, build: build, currentBuild: "202", file: URL(string: value))
        }
        #expect(accepts(expected))
        for badURL in [
            expected.replacingOccurrences(of: "https:", with: "http:"),
            expected.replacingOccurrences(of: "github.com", with: "github.com.example.org"),
            expected.replacingOccurrences(of: "yanffernandes", with: "another-owner"),
            expected.replacingOccurrences(of: "NFBrowser", with: "OtherBrowser"),
            expected.replacingOccurrences(of: "1.2.3.dmg", with: "1.2.2.dmg"),
            expected + "?redirect=https://example.org",
            expected + ".zip"
        ] {
            #expect(!accepts(badURL))
        }
        for version in ["1.2.3-beta.2", "01.2.3", "1..3", "1.2.3/../other", "+1.2.3"] {
            #expect(!accepts(expected, version: version))
        }
        for build in ["202", "100", "-1", "0203", "203.0", "18446744073709551616"] {
            #expect(!accepts(expected, build: build))
        }
        #expect(sample.notesURL?.absoluteString == "https://github.com/yanffernandes/nfbrowser/releases/tag/v1.2.3")
    }

    @Test func bundleRequiresSignedFeedsAndVerificationBeforeExtraction() throws {
        let info = try #require(Bundle.main.infoDictionary)
        #expect(info["SUFeedURL"] as? String == UpdateChannel.stable.feed.absoluteString)
        #expect(info["SUVerifyUpdateBeforeExtraction"] as? Bool == true)
        #expect(info["SURequireSignedFeed"] as? Bool == true)
        #expect(info["SUSignedFeedFailureExpirationInterval"] as? Int == 0)
        #expect(info["SUAllowsAutomaticUpdates"] as? Bool == false)
        #expect(info["SUSendProfileInfo"] as? Bool == false)
        #expect(info["SUEnableAutomaticChecks"] as? Bool == false)
    }

    @Test func twoWindowsCheckOnceAndOnlyManualChecksShowNoFeed() async throws {
        var requests = 0
        let defaults = try store()
        let service = UpdateService(defaults: defaults, probe: {
            requests += 1
            return false
        })
        service.checkForUpdates(inBackground: true)
        #expect(!service.shouldShowCard(inPrivateWindow: false))
        #expect(!service.shouldShowCard(inPrivateWindow: true))
        service.checkForUpdates(inBackground: true)
        try await settle(service)
        #expect(service.phase == .idle)
        #expect(service.lastCheck != nil)
        #expect(requests == 1)
        let next = UpdateService(defaults: defaults, probe: {
            requests += 1
            return false
        })
        next.checkForUpdates(inBackground: true)
        #expect(next.phase == .idle)
        next.checkForUpdates()
        #expect(next.shouldShowCard(inPrivateWindow: false))
        next.checkForUpdates()
        try await settle(next)
        #expect(requests == 2)
        #expect(next.phase == .unpublished)
        next.dismiss()
        #expect(next.phase == .idle)
    }

    @Test func finishingAnEarlierSparkleCycleDoesNotConsumeTheNextProbe() async throws {
        let service = try UpdateService(defaults: store(), probe: { false })
        service.checkForUpdates()
        #expect(!service.awaitingSparkleResult)
        service.endCycle()
        #expect(service.phase == .checking)
        try await settle(service)
        #expect(service.phase == .unpublished)
    }

    @Test func lateDriverCallbacksAcknowledgeAndDeclineAfterServiceTeardown() throws {
        let driver: SparkleUpdateDriver
        do {
            let owner = try UpdateService(defaults: store())
            driver = SparkleUpdateDriver(service: owner)
        }
        var replies = 0
        driver.showUserInitiatedUpdateCheck { replies += 1 }
        driver.showDownloadInitiated { replies += 1 }
        driver.showUpdaterError(URLError(.cancelled)) { replies += 1 }
        driver.showReady { choice in
            #expect(choice == .dismiss)
            replies += 1
        }
        driver.dismissUpdateInstallation()
        #expect(replies == 4)
    }

    @Test func cancelledCheckCannotReplaceANewerResult() async throws {
        var requests = 0
        let service = try UpdateService(defaults: store(), probe: {
            requests += 1
            if requests == 1 {
                try? await Task.sleep(for: .seconds(30))
                return false
            }
            throw URLError(.notConnectedToInternet)
        })
        service.checkForUpdates()
        while requests == 0 {
            await Task.yield()
        }
        service.dismiss()
        service.checkForUpdates()
        try await settle(service)
        guard case .failed = service.phase else { Issue.record("Expected a retryable error")
            return
        }
        #expect(service.lastCheck == nil)
    }

    @Test func aDevelopmentBuildCanAnnounceANewerVersionWithoutOfferingInstallation() async throws {
        let defaults = try store()
        let page = try #require(UpdateChannel.releasePage(for: "1000.2.10"))
        let service = UpdateService(defaults: defaults, probe: { true }, manualReleasePage: { page })
        service.checkForUpdates(inBackground: true)
        try await settle(service)
        #expect(service.phase == .manual("1000.2.10"))
        #expect(service.shouldShowCard(inPrivateWindow: false))
        #expect(!service.shouldShowCard(inPrivateWindow: true))
        #expect(service.release == nil)
        service.performAction()
        #expect(service.phase == .manual("1000.2.10"))
        #expect(!service.consumeApprovedRestart())
        service.dismiss()

        defaults.removeObject(forKey: "updates.lastAttempt")
        service.checkForUpdates(inBackground: true)
        try await settle(service)
        #expect(service.phase == .idle)
        service.checkForUpdates()
        try await settle(service)
        #expect(service.phase == .manual("1000.2.10"))
    }

    @Test func manualNotificationsRejectForeignOrUnstableTagsAndIgnoreOldVersions() async throws {
        for url in [
            "https://example.com/yanffernandes/nfbrowser/releases/tag/v1.0.0",
            "https://github.com/another/nfbrowser/releases/tag/v1.0.0",
            "\(UpdateChannel.releases)/tag/v1.0.0-preview.1",
            "\(UpdateChannel.releases)/tag/v1.0.0?next=https://example.com",
            "\(UpdateChannel.releases)/tag/a1.0.0"
        ] {
            let page = try #require(URL(string: url))
            #expect(UpdateChannel.stableVersion(at: page) == nil)
        }
        let oldPage = try #require(UpdateChannel.releasePage(for: "0.0.1"))
        let service = try UpdateService(defaults: store(), probe: { true }, manualReleasePage: { oldPage })
        service.checkForUpdates()
        try await settle(service)
        #expect(service.phase == .current)
        #expect(service.release == nil)
    }

    @Test func laterAppliesOnlyToTheSameBuildAndManualChecksCanBringItBack() throws {
        let service = try UpdateService(defaults: store(), probe: { false })
        var declines = 0
        func offer(_ update: BrowserUpdate) {
            service.present(
                update,
                ready: false,
                accept: { Issue.record("Unexpected download") },
                later: { declines += 1 }
            )
        }
        offer(sample)
        service.dismiss()
        service.dismiss()
        #expect(declines == 1)
        offer(sample)
        #expect(declines == 2)
        #expect(service.phase == .idle)
        offer(BrowserUpdate(version: "1.2.4", build: "204", bytes: 1, summary: nil))
        #expect(service.phase == .available)
        service.endCycle()
        service.checkForUpdates()
        offer(sample)
        #expect(service.phase == .available)
        service.dismiss()
    }

    @Test func downloadCanBeMinimizedAndCancelledExactlyOnce() throws {
        let service = try UpdateService(defaults: store())
        let driver = SparkleUpdateDriver(service: service)
        var downloads = 0
        var cancellations = 0
        service.present(sample, ready: false, accept: { downloads += 1 }, later: {})
        service.performAction()
        service.performAction()
        #expect(downloads == 1)
        driver.showDownloadInitiated { cancellations += 1 }
        driver.showDownloadDidReceiveExpectedContentLength(0)
        driver.showDownloadDidReceiveData(ofLength: 4)
        #expect(service.phase == .downloading(nil))
        driver.showDownloadDidReceiveExpectedContentLength(100)
        driver.showDownloadDidReceiveData(ofLength: 25)
        service.minimize(true)
        #expect(service.isMinimized)
        #expect(service.phase == .downloading(25))
        driver.showDownloadDidReceiveData(ofLength: UInt64.max)
        #expect(service.phase == .downloading(100))
        service.checkForUpdates()
        #expect(!service.isMinimized)
        service.dismiss()
        service.dismiss()
        driver.showDownloadDidReceiveData(ofLength: 12)
        #expect(cancellations == 1)
        #expect(service.phase == .idle)
    }

    @Test func restartIsExplicitAndCanBeRetriedAfterSavingWork() throws {
        var blocked = true
        var installs = 0
        let service = try UpdateService(defaults: store(), prepareForRestart: {
            if blocked {
                throw UpdateSession.RestartBlock.terminal
            }
        })
        let driver = SparkleUpdateDriver(service: service)
        service.present(sample, ready: false, accept: {}, later: {})
        service.performAction()
        driver.showDownloadDidStartExtractingUpdate()
        driver.showExtractionReceivedProgress(.nan)
        #expect(service.phase == .preparing(nil))
        driver.showExtractionReceivedProgress(0.5)
        #expect(service.phase == .preparing(50))
        service.dismiss()
        #expect(service.isMinimized)
        service.readyToRestart(install: { installs += 1 }, onQuit: { Issue.record("No restart was approved") })
        #expect(!service.isMinimized)
        #expect(!service.consumeApprovedRestart())
        service.performAction()
        #expect(service.phase == .ready)
        #expect(service.restartWarning != nil)
        #expect(installs == 0)
        blocked = false
        service.performAction()
        service.performAction()
        #expect(installs == 1)
        #expect(service.consumeApprovedRestart())
        #expect(!service.consumeApprovedRestart())
    }

    @Test func privateWindowsAndLiveDownloadsBlockAnUpdateRestart() throws {
        let container = try ModelConfiguration.createNFBrowserContainer(isPrivate: true)
        let context = ModelContext(container)
        let tabs = TabManager(modelContainer: container, modelContext: context, mediaController: MediaController())
        let downloads = DownloadManager(modelContainer: container, modelContext: context)
        tabs.downloadManager = downloads
        let terminal = BrowserAgentTerminalManager()
        let registry = BrowserWindowRegistry()
        let dialog = DialogManager()
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let regular = UpdateSession(tabs: tabs, agent: terminal, isPrivate: false)
        registry.register(dialog, for: window, session: regular)
        let url = try #require(URL(string: "https://example.org/test"))
        let task = BrowserDownloadTask(originalURL: url, progress: Progress(totalUnitCount: 12))
        let download = downloads.startDownload(from: task, originalURL: url, suggestedFilename: "test")
        #expect(throws: UpdateSession.RestartBlock.download) { try registry.prepareForUpdate() }
        downloads.cancelDownload(download)
        try registry.prepareForUpdate()
        let other = UpdateSession(tabs: tabs, agent: terminal, isPrivate: true)
        registry.register(dialog, for: window, session: other)
        #expect(throws: UpdateSession.RestartBlock.privateWindow) { try registry.prepareForUpdate() }
        registry.unregister(window)
        try registry.prepareForUpdate()
    }
}
