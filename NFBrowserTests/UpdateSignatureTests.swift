import Foundation
@testable import NFBrowser
import Testing

/// Run with scripts/test-updates.py. The hosted app uses Sparkle's real feed and archive verifier.
@MainActor
struct UpdateSignatureTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["NF_UPDATE_FIXTURE_DIR"] != nil))
    func signedFeedRejectsUntrustedUpdatesBeforeInstallation() async throws {
        let directory = try #require(ProcessInfo.processInfo.environment["NF_UPDATE_FIXTURE_DIR"])
        let root = URL(fileURLWithPath: directory, isDirectory: true)
        let defaults = try #require(UserDefaults(suiteName: "org.nflab.tests.\(UUID().uuidString)"))
        let service = UpdateService(defaults: defaults, prepareForRestart: {
            Issue.record("Unexpected restart for a damaged archive")
        })
        try #require(service.channel.feed.host == "127.0.0.1")
        let key = try #require(Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String)
        try #require(Data(base64Encoded: key)?.count == 32)

        for test in ["stale", "tampered", "foreign", "valid"] {
            let feed = try Data(contentsOf: root.appendingPathComponent(test + ".xml"))
            try feed.write(to: root.appendingPathComponent("appcast.xml"), options: .atomic)
            service.checkForUpdates()
            try await waitForResult(service)
            switch test {
            case "stale":
                #expect(service.phase == .current)
            case "valid":
                try #require(service.phase == .available)
                #expect(service.release?.version == "999.1.2")
                #expect(service.release?.summary == "Verified test release.")
                service.performAction()
                try await waitForResult(service)
                expectVerificationFailure(service.phase)
            default:
                expectVerificationFailure(service.phase)
                #expect(service.release == nil)
            }
            service.dismiss()
        }
        try Data().write(to: root.appendingPathComponent("passed"), options: .withoutOverwriting)
    }

    private func waitForResult(_ service: UpdateService) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while ContinuousClock.now < deadline {
            switch service.phase {
            case .checking, .downloading, .preparing:
                try await Task.sleep(for: .milliseconds(50))
            default:
                return
            }
        }
        Issue.record("Timed out waiting for the local updater")
    }

    private func expectVerificationFailure(_ phase: UpdatePhase) {
        guard case let .failed(message) = phase else {
            Issue.record("Expected verification to stop the update, got \(phase)")
            return
        }
        #expect(message.contains("Verification"))
    }
}
