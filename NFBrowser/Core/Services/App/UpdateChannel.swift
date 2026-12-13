import Foundation

/// The feed and enclosure URLs belong to this product. Never follow an inherited
/// feed preference or render HTML supplied by a release inside a browsing tab.
struct UpdateChannel {
    static let releases: URL = {
        guard let url = URL(string: "https://github.com/yanffernandes/nfbrowser/releases") else {
            preconditionFailure("Invalid NF Browser release address")
        }
        return url
    }()

    static let stable = UpdateChannel(feed: releases.appending(path: "latest/download/appcast.xml"))

    let feed: URL
    private init(feed: URL) {
        self.feed = feed
    }

    static var current: UpdateChannel {
        #if DEBUG
            // A developer can rehearse a signed update without creating a GitHub release.
            if let raw = ProcessInfo.processInfo.environment["NFBROWSER_UPDATE_PREVIEW_PORT"],
               let port = UInt16(raw), port > 1023,
               let url = URL(string: "http://127.0.0.1:\(port)/appcast.xml")
            {
                return UpdateChannel(feed: url)
            }
        #endif
        return .stable
    }

    static func validVersion(_ version: String) -> Bool {
        let components = version.split(separator: ".", omittingEmptySubsequences: false)
        return components.count == 3 && components.allSatisfy { digits in
            guard let value = UInt32(digits) else { return false }
            return String(value) == digits
        }
    }

    static func releasePage(for version: String) -> URL? {
        guard validVersion(version) else { return nil }
        return releases.appending(path: "tag/v" + version)
    }

    static func stableVersion(at page: URL) -> String? {
        let version = String(page.lastPathComponent.dropFirst())
        guard releasePage(for: version)?.absoluteString == page.absoluteString else { return nil }
        return version
    }

    func accepts(version: String, build: String, currentBuild: String, file: URL?) -> Bool {
        guard Self.validVersion(version),
              let buildNumber = UInt64(build), String(buildNumber) == build,
              let installed = UInt64(currentBuild), buildNumber > installed,
              let file
        else { return false }

        let filename = "NFBrowser-\(version)"
        #if DEBUG
            if feed.host == "127.0.0.1" {
                return file == feed.deletingLastPathComponent().appendingPathComponent(filename + ".zip")
            }
        #endif
        return file.absoluteString == "\(Self.releases)/download/v\(version)/\(filename).dmg"
    }

    /// GitHub returns 404 before the first public binary. Sparkle reports that
    /// as a generic download error, which would be misleading in a source preview.
    func hasPublishedFeed() async throws -> Bool {
        switch try await Self.head(feed).statusCode {
        case 200 ..< 300: return true
        case 404: return false
        default: throw URLError(.badServerResponse)
        }
    }

    /// Builds without the release key only offer a link. Do not parse or install an unsigned feed.
    static func latestReleasePage() async throws -> URL {
        let response = try await head(releases.appending(path: "latest"))
        guard response.statusCode == 200, let url = response.url else { throw URLError(.badServerResponse) }
        return url
    }

    private static func head(_ url: URL) async throws -> HTTPURLResponse {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = 20
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.httpMethod = "HEAD"
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.url?.scheme == url.scheme else {
            throw URLError(.badServerResponse)
        }
        return http
    }
}

struct BrowserUpdate: Equatable {
    let version: String
    let build: String
    let bytes: UInt64
    let summary: String?

    var notesURL: URL? {
        UpdateChannel.releasePage(for: version)
    }
}
