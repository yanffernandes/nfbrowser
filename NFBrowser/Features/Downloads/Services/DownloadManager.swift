import AppKit
import Combine
import Foundation
import SwiftData

@MainActor
final class DownloadManager: ObservableObject {
    @Published var isShowingDownloadsHistory = false

    weak var toastManager: ToastManager?

    private let profile: DownloadProfile
    private var profileChanges: AnyCancellable?

    var modelContext: ModelContext {
        profile.modelContext
    }

    var activeDownloads: [Download] {
        profile.activeDownloads
    }

    var recentDownloads: [Download] {
        profile.recentDownloads
    }

    var hasInFlightDownloads: Bool {
        profile.hasInFlightDownloads
    }

    var hasNonActiveDownloads: Bool {
        profile.hasNonActiveDownloads
    }

    init(profile: DownloadProfile) {
        self.profile = profile
        profileChanges = profile.objectWillChange.sink { [weak self] in
            self?.objectWillChange.send()
        }
    }

    convenience init(modelContainer: ModelContainer, modelContext _: ModelContext) {
        self.init(profile: DownloadProfile.shared(for: modelContainer))
    }

    func handleDownload(_ task: BrowserDownloadTask) {
        profile.handleDownload(task, toastManager: toastManager)
    }

    func startDownload(
        from task: BrowserDownloadTask,
        originalURL: URL,
        suggestedFilename: String,
        expectedSize: Int64 = 0
    ) -> Download {
        profile.startDownload(
            from: task,
            originalURL: originalURL,
            suggestedFilename: suggestedFilename,
            expectedSize: expectedSize,
            toastManager: toastManager
        )
    }

    func cancelDownload(_ download: Download) {
        profile.cancelDownload(download, toastManager: toastManager)
    }

    func clearCompletedDownloads() {
        profile.clearDownloads { $0.status == .completed }
    }

    func clearNonActiveDownloads() {
        profile.clearDownloads { $0.status != .downloading }
    }

    func deleteDownload(_ download: Download) {
        cancelDownload(download)
        profile.deleteDownload(download)
    }

    func openDownloadInFinder(_ download: Download) {
        guard let destinationURL = download.destinationURL else { return }
        NSWorkspace.shared.selectFile(destinationURL.path, inFileViewerRootedAtPath: "")
    }

    func openFile(_ download: Download) {
        guard let url = download.destinationURL else { return }
        NSWorkspace.shared.open(url)
    }

    /// Moves the downloaded file to Trash and removes the entry from history
    func moveToTrash(_ download: Download) {
        if let url = download.destinationURL {
            try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }
        deleteDownload(download)
    }

    /// Re-opens the original URL in the browser to re-trigger the download
    func retryDownload(_ download: Download) {
        guard let url = URL(string: download.originalURLString) else { return }
        deleteDownload(download)
        if let window = NSApp.keyWindow {
            NotificationCenter.default.post(name: .openURL, object: window, userInfo: ["url": url])
        }
    }

    func refreshRecentDownloads() {
        profile.refreshRecentDownloads()
    }
}

@MainActor
final class DownloadProfile: ObservableObject {
    private static let profiles = NSMapTable<ModelContainer, DownloadProfile>(
        keyOptions: [.weakMemory, .objectPointerPersonality],
        valueOptions: .weakMemory
    )

    static func shared(for modelContainer: ModelContainer) -> DownloadProfile {
        if let existing = profiles.object(forKey: modelContainer) {
            return existing
        }

        let profile = DownloadProfile(modelContext: ModelContext(modelContainer))
        profiles.setObject(profile, forKey: modelContainer)
        return profile
    }

    private final class Transfer {
        let task: BrowserDownloadTask
        weak var toastManager: ToastManager?
        var record: Download?
        var destination: URL?
        var progressTimer: Timer?

        init(task: BrowserDownloadTask, toastManager: ToastManager?) {
            self.task = task
            self.toastManager = toastManager
        }

        deinit {
            progressTimer?.invalidate()
        }
    }

    let modelContext: ModelContext
    @Published private(set) var recentDownloads: [Download] = []
    private(set) var hasNonActiveDownloads = false
    private var transfers: [UUID: Transfer] = [:]

    var activeDownloads: [Download] {
        transfers.values.compactMap(\.record).sorted { $0.createdAt > $1.createdAt }
    }

    var hasInFlightDownloads: Bool {
        !transfers.isEmpty
    }

    private init(modelContext: ModelContext) {
        self.modelContext = modelContext
        if let downloads = try? modelContext.fetch(FetchDescriptor<Download>()) {
            let interrupted = downloads.filter { $0.status == .downloading || $0.status == .pending }
            for download in interrupted {
                download.markFailed(error: "The download was interrupted.")
            }
            if !interrupted.isEmpty {
                try? modelContext.save()
            }
        }
        refreshRecentDownloads()
    }

    func handleDownload(_ task: BrowserDownloadTask, toastManager: ToastManager?) {
        guard transfers[task.id] == nil else { return }
        track(task, toastManager: toastManager)
    }

    func startDownload(
        from task: BrowserDownloadTask,
        originalURL: URL,
        suggestedFilename: String,
        expectedSize: Int64,
        toastManager: ToastManager?
    ) -> Download {
        let transfer = transfers[task.id] ?? track(task, toastManager: toastManager)
        return transfer.record ?? makeRecord(
            for: transfer,
            originalURL: originalURL,
            suggestedFilename: suggestedFilename,
            expectedSize: expectedSize
        )
    }

    private func makeRecord(
        for transfer: Transfer,
        originalURL: URL,
        suggestedFilename: String,
        expectedSize: Int64
    ) -> Download {
        let record = Download(
            originalURL: originalURL,
            fileName: suggestedFilename,
            fileSize: expectedSize
        )
        record.status = .downloading
        record.isActive = true
        transfer.record = record
        modelContext.insert(record)
        try? modelContext.save()
        refreshRecentDownloads()

        let taskID = transfer.task.id
        transfer.progressTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateProgress(of: taskID, expectedSize: expectedSize)
            }
        }
        transfer.toastManager?.show("Downloading \(suggestedFilename)", type: .info, icon: .system("arrow.down.circle"))
        return record
    }

    @discardableResult
    private func track(_ task: BrowserDownloadTask, toastManager: ToastManager?) -> Transfer {
        let taskID = task.id
        let transfer = Transfer(task: task, toastManager: toastManager)
        transfers[taskID] = transfer

        task.onDestinationRequest = { [weak self] response, suggestedFilename, completion in
            guard let self, let transfer = self.transfers[taskID] else {
                completion(nil)
                return
            }
            if let destination = transfer.destination {
                completion(destination)
                return
            }

            let destination = self.uniqueDestination(for: suggestedFilename)
            transfer.destination = destination
            if transfer.record == nil {
                _ = self.makeRecord(
                    for: transfer,
                    originalURL: transfer.task.originalURL,
                    suggestedFilename: suggestedFilename,
                    expectedSize: response.expectedContentLength
                )
            }
            completion(destination)
        }
        task.onRedirect = { [weak self] newURL in
            guard let self, let record = self.transfers[taskID]?.record else { return }
            record.originalURL = newURL
            record.originalURLString = newURL.absoluteString
            try? self.modelContext.save()
        }
        task.onFinish = { [weak self] in
            guard let self, let transfer = self.detachTransfer(taskID), let record = transfer.record else { return }
            if let destination = transfer.destination {
                record.markCompleted(destinationURL: destination)
                transfer.toastManager?.show("Downloaded \(record.fileName)", icon: .system("checkmark.circle"))
                NSSound(named: "Glass")?.play()
            } else {
                record.markFailed(error: "The download finished without a destination.")
                transfer.toastManager?.show("Download failed \(record.fileName)", type: .error)
            }
            self.saveAndRefresh()
        }
        task.onFail = { [weak self] error in
            guard let self, let transfer = self.detachTransfer(taskID), let record = transfer.record else { return }
            record.markFailed(error: error.localizedDescription)
            transfer.toastManager?.show("Download failed \(record.fileName)", type: .error)
            self.saveAndRefresh()
        }

        return transfer
    }

    func cancelDownload(_ download: Download, toastManager: ToastManager?) {
        guard let taskID = transfers.first(where: { $0.value.record?.id == download.id })?.key,
              let transfer = detachTransfer(taskID), let record = transfer.record
        else { return }

        record.markCancelled()
        transfer.task.cancel()
        saveAndRefresh()
        (toastManager ?? transfer.toastManager)?.show(
            "Download cancelled \(record.fileName)",
            type: .info,
            icon: .system("xmark.circle")
        )
    }

    func clearDownloads(where matches: (Download) -> Bool) {
        guard let downloads = try? modelContext.fetch(FetchDescriptor<Download>()) else { return }
        let activeIDs = Set(activeDownloads.map(\.id))
        for download in downloads where !activeIDs.contains(download.id) && matches(download) {
            modelContext.delete(download)
        }
        saveAndRefresh()
    }

    func deleteDownload(_ download: Download) {
        guard download.modelContext === modelContext else { return }
        modelContext.delete(download)
        saveAndRefresh()
    }

    func refreshRecentDownloads() {
        let limit = 50
        var descriptor = FetchDescriptor<Download>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        descriptor.fetchLimit = limit
        guard let downloads = try? modelContext.fetch(descriptor) else { return }

        hasNonActiveDownloads = downloads.contains { $0.status != .downloading }
        if !hasNonActiveDownloads, downloads.count == limit,
           let count = try? modelContext.fetchCount(FetchDescriptor<Download>())
        {
            hasNonActiveDownloads = count > activeDownloads.count
        }
        recentDownloads = downloads
    }

    private func saveAndRefresh() {
        try? modelContext.save()
        refreshRecentDownloads()
    }

    private func updateProgress(of taskID: UUID, expectedSize: Int64) {
        guard let transfer = transfers[taskID], let record = transfer.record else { return }
        let progress = transfer.task.progress
        let downloadedBytes = progress.completedUnitCount
        let totalBytes = progress.totalUnitCount > 0 ? progress.totalUnitCount : expectedSize
        guard record.downloadedBytes != downloadedBytes || record.fileSize != totalBytes else { return }

        record.updateProgress(downloadedBytes: downloadedBytes, totalBytes: totalBytes)
        try? modelContext.save()
        DispatchQueue.main.async { [weak self] in
            self?.objectWillChange.send()
        }
    }

    private func detachTransfer(_ taskID: UUID) -> Transfer? {
        guard let transfer = transfers.removeValue(forKey: taskID) else { return nil }
        transfer.progressTimer?.invalidate()
        transfer.task.onDestinationRequest = nil
        transfer.task.onRedirect = nil
        transfer.task.onFinish = nil
        transfer.task.onFail = nil
        return transfer
    }

    private func uniqueDestination(for filename: String) -> URL {
        let directory = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
        let url = directory.appendingPathComponent(filename)
        let reserved = Set(transfers.values.compactMap(\.destination))
        var candidate = url
        var counter = 1

        while reserved.contains(candidate) || FileManager.default.fileExists(atPath: candidate.path) {
            let basename = url.deletingPathExtension().lastPathComponent
            let ext = url.pathExtension
            let next = ext.isEmpty ? "\(basename) (\(counter))" : "\(basename) (\(counter)).\(ext)"
            candidate = directory.appendingPathComponent(next)
            counter += 1
        }

        return candidate
    }
}
