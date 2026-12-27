import Foundation
import Testing
@testable import tvBar

@Suite("DiagnosticsLog")
struct DiagnosticsLogTests {
    private func makeFixture() -> (tempDir: URL, defaults: UserDefaults, suiteName: String) {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tvBarTests.DiagnosticsLog.\(UUID().uuidString)", isDirectory: true)
        let suiteName = "tvBarTests.DiagnosticsLog.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (tempDir, defaults, suiteName)
    }

    @Test func redactURLStripsQueryAndFragment() {
        #expect(
            DiagnosticsLog.redactURL("https://example.com/watch?v=secret&token=abc#t=12")
                == "https://example.com/watch"
        )
        #expect(
            DiagnosticsLog.redactURL("wss://192.168.1.20:3001/pointer#frag")
                == "wss://192.168.1.20:3001/pointer"
        )
        #expect(
            DiagnosticsLog.redactURL("https://example.com/clean/path")
                == "https://example.com/clean/path"
        )
    }

    @Test func redactURLsInText() {
        let input = "Opening https://example.com/video?token=supersecret&x=1 and ws://192.168.1.5:3000/s?key=123#top done"
        let output = DiagnosticsLog.redactURLs(in: input)
        #expect(output == "Opening https://example.com/video and ws://192.168.1.5:3000/s done")
        #expect(!output.contains("supersecret"))
        #expect(!output.contains("key=123"))
        #expect(!output.contains("#top"))
    }

    @Test func disabledLoggerHasZeroWorkAndNoFileCreated() {
        let (tempDir, defaults, suiteName) = makeFixture()
        defer {
            try? FileManager.default.removeItem(at: tempDir)
            defaults.removePersistentDomain(forName: suiteName)
        }

        let logURL = tempDir.appendingPathComponent("tvbar.log")
        let store = DiagnosticsLogStore(logURL: logURL, defaults: defaults)
        var evaluated = false
        store.log("test", {
            evaluated = true
            return "should not run"
        }())

        #expect(!evaluated)
        #expect(!FileManager.default.fileExists(atPath: logURL.path))
    }

    @Test func persistenceAndTrimmingByLineAndByteLimits() throws {
        let (tempDir, defaults, suiteName) = makeFixture()
        defer {
            try? FileManager.default.removeItem(at: tempDir)
            defaults.removePersistentDomain(forName: suiteName)
        }

        let logURL = tempDir.appendingPathComponent("tvbar.log")
        let store = DiagnosticsLogStore(logURL: logURL, defaults: defaults, maxBytes: 260, maxLines: 4)
        store.isEnabled = true

        #expect(defaults.bool(forKey: DiagnosticsLog.enabledDefaultsKey))

        for i in 1...10 {
            store.log("net", "line-\(i) https://host.local/p?secret=\(i)")
        }

        let content = try String(contentsOf: logURL, encoding: .utf8)
        let lines = content.split(separator: "\n")
        #expect(lines.count <= 4)
        #expect(Data(content.utf8).count <= 260)
        #expect(!content.contains("secret="))
        #expect(content.contains("line-10"))
    }
}
