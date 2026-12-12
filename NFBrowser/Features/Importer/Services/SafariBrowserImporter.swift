// Adapted from Zigzag and modified for NF Browser. Copyright 2026 Zigao Wang.
// Apache-2.0. See Vendor/Zigzag/LICENSE and Vendor/Zigzag/NOTICE.

import Foundation

/// Safari's bookmarks and history. Its passwords stay in the Passwords app, so they come from an export.
enum SafariBrowserImporter {
    static let bundleID = "com.apple.Safari"
    private static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Safari", isDirectory: true)
    }

    static var hasAccess: Bool {
        FileManager.default.isReadableFile(atPath: folder.appendingPathComponent("Bookmarks.plist").path)
    }

    static func read(_ choice: ChromiumBrowserImporter.Choice) -> BrowserImportBatch {
        var batch = BrowserImportBatch()
        if choice.contains(.passwords) {
            batch.problems.append(BrowserImportProblem(
                message: "Safari’s passwords are kept by the Passwords app. Export them there (File › Export All Passwords), then choose the file here.",
                fix: .chooseFile
            ))
        }
        guard choice.contains(.bookmarks) || choice.contains(.history) else { return batch }
        guard hasAccess else {
            batch.problems.append(BrowserImportProblem(
                message: "To bring over Safari’s bookmarks and history, export them from Safari (File › Export Browsing Data) and choose that file here.",
                fix: .chooseFile
            ))
            return batch
        }
        if choice.contains(.bookmarks) {
            batch.bookmarks = bookmarks()
        }
        if choice.contains(.history) {
            batch.history = history()
        }
        return batch
    }

    static func readExport(_ zip: URL) -> BrowserImportBatch {
        var batch = BrowserImportBatch()
        let unpacked = FileManager.default.temporaryDirectory
            .appendingPathComponent("nfbrowser-safari-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: unpacked) }
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", zip.path, unpacked.path]
        let unreadable = BrowserImportProblem(
            message: "\(zip.lastPathComponent) isn’t a Safari export NF Browser can open. In Safari, choose File › Export Browsing Data, then choose the zip it makes.",
            fix: .none
        )
        guard (try? unzip.run()) != nil else {
            batch.problems.append(unreadable)
            return batch
        }
        unzip.waitUntilExit()
        guard unzip.terminationStatus == 0 else {
            batch.problems.append(unreadable)
            return batch
        }
        let files = FileManager.default.enumerator(at: unpacked, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL } ?? []
        for file in files {
            absorb(file, into: &batch)
        }
        if batch.logins.isEmpty, batch.bookmarks.isEmpty, batch.history.isEmpty, batch.problems.isEmpty {
            batch.problems.append(unreadable)
        }
        return batch
    }

    static func netscapeBookmarks(_ file: URL) -> [BrowserImportBatch.Bookmark] {
        guard let html = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return netscapeBookmarks(html: html)
    }

    static func netscapeBookmarks(html: String) -> [BrowserImportBatch.Bookmark] {
        guard let pattern = try? NSRegularExpression(
            pattern: #"<A[^>]*HREF="([^"]+)"[^>]*>([^<]*)</A>"#,
            options: [.caseInsensitive]
        ) else { return [] }
        return pattern.matches(in: html, range: NSRange(html.startIndex..., in: html)).compactMap { match in
            guard let urlRange = Range(match.range(at: 1), in: html),
                  let titleRange = Range(match.range(at: 2), in: html),
                  let url = URL(string: decodeEntities(String(html[urlRange]))),
                  url.scheme == "http" || url.scheme == "https"
            else { return nil }
            let title = decodeEntities(String(html[titleRange])).trimmingCharacters(in: .whitespacesAndNewlines)
            return BrowserImportBatch.Bookmark(
                url: url,
                title: title.isEmpty ? (url.host ?? url.absoluteString) : title
            )
        }
    }

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}"]
        var result = ""
        var rest = text[...]
        while let amp = rest.firstIndex(of: "&") {
            result += rest[..<amp]
            let after = rest[rest.index(after: amp)...]
            if let semi = after.prefix(10).firstIndex(of: ";"), let decoded = entity(
                String(after[..<semi]),
                named: named
            ) {
                result += decoded
                rest = after[after.index(after: semi)...]
                continue
            }
            result += "&"
            rest = after
        }
        return result + rest
    }

    static func historyJSON(_ file: URL) -> [BrowserImportBatch.Visit] {
        guard let data = try? Data(contentsOf: file),
              let json = try? JSONSerialization.jsonObject(with: data)
        else { return [] }
        var result: [BrowserImportBatch.Visit] = []
        walkHistory(json, into: &result)
        return result
    }

    private static func bookmarks() -> [BrowserImportBatch.Bookmark] {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("Bookmarks.plist")),
              let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return [] }
        var result: [BrowserImportBatch.Bookmark] = []
        walkPlist(root, path: [], depth: 0, into: &result)
        return result
    }

    private static func history() -> [BrowserImportBatch.Visit] {
        guard let db = SQLiteCopyReader(folder.appendingPathComponent("History.db")) else { return [] }
        var result: [BrowserImportBatch.Visit] = []
        let sql = """
        SELECT i.url, COALESCE(v.title, ''), i.visit_count, MAX(v.visit_time) FROM history_items i
        JOIN history_visits v ON v.history_item = i.id GROUP BY i.id
        ORDER BY MAX(v.visit_time) DESC LIMIT 20000
        """
        db.rows(sql) { row in
            guard let url = URL(string: row.string(0)), ImportURL.shouldRecord(url) else { return }
            result.append(BrowserImportBatch.Visit(
                url: url,
                title: row.string(1),
                count: Int(row.int(2)),
                date: Date(timeIntervalSinceReferenceDate: Double(row.int(3)))
            ))
        }
        return result
    }

    private static func absorb(_ file: URL, into batch: inout BrowserImportBatch) {
        switch file.pathExtension.lowercased() {
        case "csv":
            if case let .success((_, csv)) = CSVPasswordImporter.read(file) {
                batch.logins += csv.logins
                batch.problems += csv.problems
            }
        case "html":
            batch.bookmarks += netscapeBookmarks(file)
        case "json":
            batch.history += historyJSON(file)
        default:
            break
        }
    }

    private static func walkPlist(
        _ node: [String: Any],
        path: [String],
        depth: Int,
        into result: inout [BrowserImportBatch.Bookmark]
    ) {
        if node["Title"] as? String == "com.apple.ReadingList" {
            return
        }
        if node["WebBookmarkType"] as? String == "WebBookmarkTypeLeaf",
           let string = node["URLString"] as? String,
           let url = URL(string: string),
           url.scheme == "http" || url.scheme == "https"
        {
            let title = (node["URIDictionary"] as? [String: Any])?["title"] as? String
            result.append(BrowserImportBatch.Bookmark(url: url, title: title ?? url.host ?? string, folders: path))
        }
        for child in node["Children"] as? [[String: Any]] ?? [] {
            let isFolder = child["WebBookmarkType"] as? String == "WebBookmarkTypeList"
            let name = (child["Title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Folder"
            let next = isFolder && depth >= 1 ? path + [name] : path
            walkPlist(child, path: next, depth: depth + 1, into: &result)
        }
    }

    private static func walkHistory(_ value: Any, into result: inout [BrowserImportBatch.Visit]) {
        if let entry = value as? [String: Any],
           let string = entry["url"] as? String,
           let url = URL(string: string),
           ImportURL.shouldRecord(url)
        {
            let micros = (entry["time_usec"] as? Double) ?? (entry["time"] as? Double).map { $0 * 1_000_000 } ?? 0
            let date = micros > 0 ? Date(timeIntervalSince1970: micros / 1_000_000) : Date()
            result.append(BrowserImportBatch.Visit(
                url: url,
                title: entry["title"] as? String ?? "",
                count: (entry["visit_count"] as? Int) ?? 1,
                date: date
            ))
            return
        }
        if let array = value as? [Any] {
            array.forEach { walkHistory($0, into: &result) }
        } else if let object = value as? [String: Any] {
            object.values.forEach { walkHistory($0, into: &result) }
        }
    }

    private static func entity(_ name: String, named: [String: String]) -> String? {
        if name.hasPrefix("#x") || name.hasPrefix("#X") {
            return UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
        }
        if name.hasPrefix("#") {
            return UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
        }
        return named[name.lowercased()]
    }
}
