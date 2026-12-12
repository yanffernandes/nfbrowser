import Foundation
import Testing

struct BundledNoticesTests {
    @Test func theAboutPanelCanLocateTheNoticesAndTheirLocalLinks() throws {
        let index = try #require(Bundle.main.url(
            forResource: "THIRD_PARTY_NOTICES",
            withExtension: "md",
            subdirectory: "Licenses"
        ))
        let directory = index.deletingLastPathComponent()
        let text = try String(contentsOf: index, encoding: .utf8)
        #expect(text.contains("Ora Browser"))

        var paths = ["LICENSE", "Vendor/Zigzag/NOTICE", "Chromium-Credits.html"]
        for link in text.matches(of: /\]\((Vendor\/[^)]+)\)/) {
            paths.append(String(link.output.1))
        }

        for path in Set(paths) {
            let file = directory.appendingPathComponent(path)
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize
            #expect((size ?? 0) > 0, "Missing or empty license resource at \(path)")
        }
    }
}
