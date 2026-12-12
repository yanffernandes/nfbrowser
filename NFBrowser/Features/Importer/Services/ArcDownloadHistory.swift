import Foundation
import SwiftData

enum ArcDownloadHistory {
    /// Object URLs and inline data cannot be used to repeat a download after leaving Arc.
    /// Keep the local file link when available, without saving a second copy of its contents.
    static func read(at file: URL) -> [ArcDownloadImportRecord] {
        guard let database = SQLiteCopyReader(file) else { return [] }
        let query = """
        SELECT d.current_path, d.target_path, d.start_time, d.received_bytes, d.total_bytes, d.state, d.end_time,
               COALESCE((SELECT url FROM downloads_url_chains c WHERE c.id = d.id
                         ORDER BY c.chain_index LIMIT 1), d.site_url)
        FROM downloads d
        """
        var records: [ArcDownloadImportRecord] = []
        database.rows(query) { row in
            let current = row.string(0)
            let target = row.string(1)
            let path = FileManager.default.fileExists(atPath: current) || target.isEmpty ? current : target
            let name = path.isEmpty ? "Downloaded file" : URL(fileURLWithPath: path).lastPathComponent
            let source = row.string(7)
            let url: URL
            if source.hasPrefix("http://") || source.hasPrefix("https://"),
               let webURL = URL(string: source), ImportURL.shouldRecord(webURL)
            {
                url = webURL
            } else if path.hasPrefix("/") {
                url = URL(fileURLWithPath: path)
            } else if let blank = URL(string: "about:blank") {
                url = blank
            } else {
                return
            }
            records.append(ArcDownloadImportRecord(
                url: url, fileName: name, targetPath: path,
                fileSize: row.int(4), downloadedBytes: row.int(3),
                state: Int(row.int(5)), startedAt: ChromiumCrypto.date(row.int(2)) ?? .distantPast,
                completedAt: ChromiumCrypto.date(row.int(6))
            ))
        }
        return records
    }

    @MainActor
    static func merge(_ records: [ArcDownloadImportRecord], in context: ModelContext) throws -> Int {
        func key(_ name: String, _ date: Date) -> String {
            "\(name)|\(date.timeIntervalSinceReferenceDate)"
        }
        let existing = try context.fetch(FetchDescriptor<Download>())
        var known = Set(existing.map { key($0.fileName, $0.createdAt) })
        var added = 0
        for record in records where known.insert(key(record.fileName, record.startedAt)).inserted {
            let download = Download(
                originalURL: record.url,
                fileName: record.fileName,
                fileSize: record.fileSize,
                downloadedBytes: record.downloadedBytes,
                createdAt: record.startedAt
            )
            if record.targetPath.hasPrefix("/"), FileManager.default.fileExists(atPath: record.targetPath) {
                download.destinationURL = URL(fileURLWithPath: record.targetPath)
            }
            download.status = switch record.state {
            case 1: .completed
            case 2: .cancelled
            default: .failed
            }
            if download.status == .completed {
                download.progress = 1
                download.displayProgress = 1
                download.completedAt = record.completedAt
            } else {
                download.error = "This download did not finish in Arc."
            }
            context.insert(download)
            added += 1
        }
        try context.save()
        return added
    }
}
