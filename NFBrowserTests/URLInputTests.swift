import Foundation
@testable import NFBrowser
import Testing

struct URLInputTests {
    @Test func fileURLConstructionAndValidation() throws {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("test page \(UUID().uuidString).html")
        try Data("<title>Local</title>".utf8).write(to: file, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: file) }

        #expect(file.absoluteString.contains("%20"))
        for input in [file.path, file.absoluteString] {
            #expect(isValidURL(input))
            let url = try #require(constructURL(from: input))
            #expect(url.isFileURL)
            #expect(url.standardizedFileURL == file.standardizedFileURL)
        }
        #expect(constructURL(from: file.deletingLastPathComponent().path)?.isFileURL == true)
    }

    @Test func aboutAndDataSchemesRequirePayload() {
        #expect(isValidURL("about:blank"))
        #expect(constructURL(from: "data:text/html,hello world")?.scheme == "data")
        #expect(!isValidURL("data: science jobs"))
        #expect(constructURL(from: "data: science jobs") == nil)
        #expect(constructURL(from: "about: me") == nil)
    }
}
