import Foundation
@testable import NFBrowser
import SwiftData
import Testing
@preconcurrency import WebKit

@MainActor
struct DownloadLifecycleTests {
    private let store: ModelContainer
    private let context: ModelContext
    private let url: URL

    init() throws {
        store = try ModelContainer(
            for: Download.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = ModelContext(store)
        url = try #require(URL(string: "about:blank"))
    }

    @Test func interruptedTransferIsRecoveredWhenProfileOpens() throws {
        let interrupted = Download(originalURL: url, fileName: "interrupted")
        interrupted.status = .downloading
        let id = interrupted.id
        context.insert(interrupted)
        try context.save()

        let manager = DownloadManager(modelContainer: store, modelContext: ModelContext(store))
        let recovered = try #require(manager.recentDownloads.first { $0.id == id })

        #expect(manager.activeDownloads.isEmpty)
        #expect(!manager.hasInFlightDownloads)
        #expect(recovered.status == .failed)
        let fresh = ModelContext(store)
        let saved = try #require(fresh.fetch(FetchDescriptor<Download>()).first { $0.id == id })
        #expect(saved.status == .failed)
    }

    @Test func siblingWindowCanCancelLiveDownloadWithoutSharingPanelState() throws {
        let first = DownloadManager(modelContainer: store, modelContext: context)
        let task = TestDownloadTask(url: url)
        first.handleDownload(task)
        _ = requestDestination(of: task)
        let active = try #require(first.activeDownloads.first)
        defer {
            if first.hasInFlightDownloads {
                first.cancelDownload(active)
            }
        }

        let second = DownloadManager(modelContainer: store, modelContext: ModelContext(store))
        second.isShowingDownloadsHistory = true
        #expect(!first.isShowingDownloadsHistory)
        #expect(second.hasInFlightDownloads)

        let siblingRecord = try #require(second.activeDownloads.first)
        #expect(siblingRecord.id == active.id)
        second.cancelDownload(siblingRecord)

        #expect(task.cancelCount == 1)
        #expect(!first.hasInFlightDownloads)
        #expect(first.activeDownloads.isEmpty)
        #expect(first.recentDownloads.first?.status == .cancelled)
    }

    @Test func downloadCanFinishAfterOriginatingWindowIsReleased() throws {
        let sibling = DownloadManager(modelContainer: store, modelContext: context)
        let task = TestDownloadTask(url: url)
        weak var released: DownloadManager?
        do {
            let origin = DownloadManager(modelContainer: store, modelContext: ModelContext(store))
            released = origin
            origin.handleDownload(task)
        }

        #expect(released == nil)
        #expect(sibling.hasInFlightDownloads)
        let destination = try #require(requestDestination(of: task))
        let record = try #require(sibling.activeDownloads.first)
        task.onFinish?()

        #expect(record.status == .completed)
        #expect(record.destinationURL == destination)
        #expect(!sibling.hasInFlightDownloads)
    }

    @Test func simultaneousDownloadsInSiblingWindowsUseDifferentDestinations() throws {
        let first = DownloadManager(modelContainer: store, modelContext: context)
        let second = DownloadManager(modelContainer: store, modelContext: ModelContext(store))
        let firstTask = TestDownloadTask(url: url)
        let secondTask = TestDownloadTask(url: url)
        let filename = "nfbrowser-\(UUID()).txt"
        first.handleDownload(firstTask)
        second.handleDownload(secondTask)
        defer {
            firstTask.onFail?(URLError(.cancelled))
            secondTask.onFail?(URLError(.cancelled))
        }

        let firstDestination = try #require(requestDestination(of: firstTask, filename: filename))
        let secondDestination = try #require(requestDestination(of: secondTask, filename: filename))
        #expect(firstDestination != secondDestination)
    }

    @Test func separateProfileCannotSeePendingOrActiveDownloads() throws {
        let manager = DownloadManager(modelContainer: store, modelContext: context)
        let task = TestDownloadTask(url: url)
        manager.handleDownload(task)
        let otherStore = try ModelContainer(
            for: Download.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let other = DownloadManager(modelContainer: otherStore, modelContext: ModelContext(otherStore))

        #expect(manager.hasInFlightDownloads)
        #expect(!other.hasInFlightDownloads)
        #expect(other.activeDownloads.isEmpty)

        _ = requestDestination(of: task)
        let active = try #require(manager.activeDownloads.first)
        defer { manager.cancelDownload(active) }
        other.refreshRecentDownloads()
        #expect(other.recentDownloads.isEmpty)
        #expect(other.activeDownloads.isEmpty)
    }

    @Test func clearHistoryRemovesEntriesPastDisplayLimitAndKeepsLiveTransfers() throws {
        let manager = DownloadManager(modelContainer: store, modelContext: context)
        let task = TestDownloadTask(url: url)
        manager.handleDownload(task)
        _ = requestDestination(of: task)
        let live = try #require(manager.activeDownloads.first)
        let liveID = live.id
        defer { manager.cancelDownload(live) }

        for index in 0 ..< 55 {
            let completed = Download(originalURL: url, fileName: "completed-\(index)", createdAt: .distantFuture)
            completed.markCompleted(destinationURL: URL(fileURLWithPath: "/synthetic/file"))
            context.insert(completed)
            let cancelled = Download(originalURL: url, fileName: "cancelled-\(index)", createdAt: .distantFuture)
            cancelled.markCancelled()
            context.insert(cancelled)
        }
        try context.save()
        manager.refreshRecentDownloads()
        try #require(manager.recentDownloads.count == 50)

        manager.clearCompletedDownloads()
        let afterCompleted = try ModelContext(store).fetch(FetchDescriptor<Download>())
        #expect(afterCompleted.count == 56)
        #expect(afterCompleted.allSatisfy { $0.status != .completed })
        #expect(afterCompleted.contains { $0.id == liveID && $0.status == .downloading })

        manager.clearNonActiveDownloads()
        let afterClear = try ModelContext(store).fetch(FetchDescriptor<Download>())
        #expect(afterClear.map(\.id) == [liveID])
        #expect(task.cancelCount == 0)
    }

    @Test func terminalCallbacksReleaseTasks() throws {
        let manager = DownloadManager(modelContainer: store, modelContext: context)
        for outcome in [DownloadStatus.cancelled, .completed, .failed] {
            weak var retained: TestDownloadTask?
            do {
                let task = TestDownloadTask(url: url)
                retained = task
                manager.handleDownload(task)
                _ = requestDestination(of: task)
                let record = try #require(manager.activeDownloads.first)
                switch outcome {
                case .cancelled:
                    manager.cancelDownload(record)
                case .completed:
                    task.onFinish?()
                case .failed:
                    task.onFail?(URLError(.networkConnectionLost))
                default:
                    Issue.record("Unexpected test outcome")
                }
                #expect(record.status == outcome)
            }
            #expect(retained == nil)
            #expect(!manager.hasInFlightDownloads)
        }
    }

    @Test func webKitFailureReleasesTheTransferWithoutAUserCancellation() async throws {
        let manager = DownloadManager(modelContainer: store, modelContext: context)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let download = await view.startDownload(using: URLRequest(url: missing))
        let task = WebKitDownloadTask(download: download, originalURL: missing)
        manager.handleDownload(task)
        try #require(manager.hasInFlightDownloads)
        for _ in 0 ..< 100 {
            if !manager.hasInFlightDownloads {
                break
            }
            try await Task.sleep(for: .milliseconds(30))
        }
        #expect(!manager.hasInFlightDownloads)
        #expect(manager.activeDownloads.isEmpty)
        #expect(manager.recentDownloads.allSatisfy { $0.status == .failed })
        withExtendedLifetime(view) {}
    }

    @Test func failureBeforeDestinationDiscardsDelayedRequest() throws {
        let manager = DownloadManager(modelContainer: store, modelContext: context)
        weak var retained: TestDownloadTask?
        do {
            let task = TestDownloadTask(url: url)
            retained = task
            manager.handleDownload(task)
            let delayedRequest = try #require(task.onDestinationRequest)
            task.onFail?(URLError(.networkConnectionLost))

            var receivedCompletion = false
            delayedRequest(response, "late.txt") { destination in
                #expect(destination == nil)
                receivedCompletion = true
            }
            #expect(receivedCompletion)
        }
        #expect(retained == nil)
        #expect(!manager.hasInFlightDownloads)
        #expect(manager.recentDownloads.isEmpty)
    }

    private var response: URLResponse {
        URLResponse(url: url, mimeType: "text/plain", expectedContentLength: 10, textEncodingName: nil)
    }

    private func requestDestination(
        of task: BrowserDownloadTask,
        filename: String = "nfbrowser-\(UUID()).txt"
    ) -> URL? {
        var destination: URL?
        task.onDestinationRequest?(response, filename) { destination = $0 }
        return destination
    }
}

private final class TestDownloadTask: BrowserDownloadTask {
    private(set) var cancelCount = 0

    init(url: URL) {
        super.init(originalURL: url, progress: Progress(totalUnitCount: 10))
    }

    override func cancel() {
        cancelCount += 1
        onFail?(URLError(.cancelled))
    }
}
