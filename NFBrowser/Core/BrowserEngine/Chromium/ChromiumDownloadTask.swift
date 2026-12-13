import Foundation

/// A Chromium download reported to the app's DownloadManager through BrowserDownloadTask.
final class ChromiumDownloadTask: BrowserDownloadTask {
    private let download: NFChromiumDownload
    private var isSettled = false
    var onSettled: (() -> Void)?

    init(download: NFChromiumDownload) {
        self.download = download
        let fallbackURL = URL(string: "about:blank") ?? URL(fileURLWithPath: "/")
        super.init(
            originalURL: download.url ?? download.originalURL ?? fallbackURL,
            progress: Progress(totalUnitCount: max(download.totalBytes, 0))
        )
    }

    override func cancel() {
        guard !isSettled else { return }
        settle()
        download.cancel()
    }

    func pageWillClose() {
        guard !isSettled else { return }
        cancel()
        onFail?(NSError(
            domain: NSURLErrorDomain,
            code: NSURLErrorCancelled,
            userInfo: [NSLocalizedDescriptionKey: "The tab was closed before the download finished."]
        ))
    }

    func update(from download: NFChromiumDownload) {
        if download.totalBytes > 0 {
            progress.totalUnitCount = download.totalBytes
        }
        progress.completedUnitCount = download.receivedBytes

        guard !isSettled else { return }
        if download.isComplete {
            settle()
            onFinish?()
        } else if download.isCanceled || download.isInterrupted {
            settle()
            let reason = download.isCanceled ? "The download was cancelled." : "The download was interrupted."
            onFail?(NSError(
                domain: NSURLErrorDomain,
                code: download.isCanceled ? NSURLErrorCancelled : NSURLErrorNetworkConnectionLost,
                userInfo: [NSLocalizedDescriptionKey: reason]
            ))
        }
    }

    private func settle() {
        isSettled = true
        let handler = onSettled
        onSettled = nil
        handler?()
    }
}
