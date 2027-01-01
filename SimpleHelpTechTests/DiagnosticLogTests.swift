import XCTest
@testable import SimpleHelpTech

final class DiagnosticLogTests: XCTestCase {
    func testRingBufferKeepsOnlyTheNewestEntries() {
        let log = DiagnosticsLog(capacity: 3, fileURL: temporaryLogURL())
        log.log("session", "one")
        log.log("session", "two")
        log.log("session", "three")
        log.log("session", "four")
        let messages = log.snapshot().map(\.message)
        XCTAssertEqual(messages, ["two", "three", "four"])
    }

    func testRedactionRemovesPasswordsTokensAndAuthHeaders() {
        let raw = "password=hunter2 sessionToken=abc123 Authorization: Bearer super-secret Cookie: SG_SESSION=cookie-value"
        let redacted = DiagnosticRedaction.redact(raw)
        XCTAssertFalse(redacted.contains("hunter2"))
        XCTAssertFalse(redacted.contains("abc123"))
        XCTAssertFalse(redacted.contains("super-secret"))
        XCTAssertFalse(redacted.contains("cookie-value"))
        XCTAssertTrue(redacted.contains("[redacted]"))

        let log = DiagnosticsLog(capacity: 10, fileURL: temporaryLogURL())
        log.log("auth", raw)
        let stored = log.snapshot().first?.message ?? ""
        XCTAssertFalse(stored.contains("hunter2"))
        XCTAssertFalse(stored.contains("abc123"))
    }

    func testHeaderIncludesVersionDeviceScreenAndServerWithoutCredentials() {
        let header = DiagnosticHeaderContext(
            appVersion: "2.1.8",
            build: "99",
            systemName: "iOS",
            systemVersion: "27.1",
            deviceModel: "iPhone (iPhone18,1)",
            screenBounds: "0,0 440x956",
            screenScale: "3.00",
            nativeBounds: "0,0 1320x2868",
            windowBounds: "0,0 440x956",
            serverHost: "hpconnect.me",
            generatedAt: Date(timeIntervalSince1970: 0)
        )
        let text = header.rendered()
        XCTAssertTrue(text.contains("App: v2.1.8 (build 99)"))
        XCTAssertTrue(text.contains("System: iOS 27.1"))
        XCTAssertTrue(text.contains("Device: iPhone (iPhone18,1)"))
        XCTAssertTrue(text.contains("Screen: bounds=0,0 440x956 scale=3.00 native=0,0 1320x2868"))
        XCTAssertTrue(text.contains("Window: 0,0 440x956"))
        XCTAssertTrue(text.contains("Server: hpconnect.me"))
        XCTAssertFalse(text.localizedCaseInsensitiveContains("password="))
        XCTAssertEqual(DiagnosticDeviceInfo.sanitizedHost("https://user:secret@hpconnect.me/path"), "hpconnect.me")
    }

    func testCopyOutputStartsWithHeaderAndIncludesRedactedLines() {
        let log = DiagnosticsLog(capacity: 10, fileURL: temporaryLogURL())
        log.log("monitor", "Switch requested Monitor 2")
        log.log("auth", "password=should-not-leak")
        let header = DiagnosticHeaderContext(
            appVersion: "2.1.8",
            build: "99",
            systemName: "iOS",
            systemVersion: "27.1",
            deviceModel: "iPhone",
            screenBounds: "0,0 390x844",
            screenScale: "3.00",
            nativeBounds: "0,0 1170x2532",
            windowBounds: "0,0 390x844",
            serverHost: "hpconnect.me",
            generatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let copied = log.exportText(header: header)
        XCTAssertTrue(copied.hasPrefix("SimpleHelp Technician Diagnostic Log"))
        XCTAssertTrue(copied.contains("App: v2.1.8 (build 99)"))
        XCTAssertTrue(copied.contains("Server: hpconnect.me"))
        XCTAssertTrue(copied.contains("Lines: 2"))
        XCTAssertTrue(copied.contains("Switch requested Monitor 2"))
        XCTAssertFalse(copied.contains("should-not-leak"))
        XCTAssertEqual(log.copyLineCount(), 2)
    }

    func testLogsReloadFromDiskAfterTheInMemoryBufferIsGone() {
        let url = temporaryLogURL()
        let writer = DiagnosticsLog(capacity: 10, fileURL: url)
        writer.log("session", "persisted across disconnect")
        writer.flushPendingWrites()
        let reader = DiagnosticsLog(capacity: 10, fileURL: url)
        XCTAssertEqual(reader.snapshot().map(\.message), ["persisted across disconnect"])
    }

    func testBufferedLogsSurviveAnExplicitFlushBeforeReload() {
        let url = temporaryLogURL()
        let writer = DiagnosticsLog(capacity: 10, fileURL: url)
        writer.log("session", "Setup inbound", severity: .info, details: "plane=1 type=10026010")
        writer.log("session", "Unpacking session notification batch")
        writer.flushPendingWrites()
        let reader = DiagnosticsLog(capacity: 10, fileURL: url)
        XCTAssertEqual(
            reader.snapshot().map(\.message),
            ["Setup inbound", "Unpacking session notification batch"]
        )
    }

    func testExportIncludesConnectAndFirstFrameDiagnostics() {
        let log = DiagnosticsLog(capacity: 20, fileURL: temporaryLogURL())
        log.log("session", "Connect timeout 40s attempt=0")
        log.log("session", "Server ping elapsedMs=127")
        log.warning("screen", "No screen tile drawn; resending grab, continuous send, and full frame", details: "retry=1 binaryFrames=0")
        log.log("session", "First screen tile drawn")
        let exported = log.exportText()
        XCTAssertTrue(exported.contains("Connect timeout 40s attempt=0"))
        XCTAssertTrue(exported.contains("Server ping elapsedMs=127"))
        XCTAssertTrue(exported.contains("resending grab, continuous send, and full frame"))
        XCTAssertTrue(exported.contains("First screen tile drawn"))
    }

    func testWarningsAreWrittenToDiskWithoutWaitingForTheBuffer() {
        let url = temporaryLogURL()
        let writer = DiagnosticsLog(capacity: 10, fileURL: url)
        writer.warning("session", "Timed out waiting for transaction response", details: "elapsedMs=20030")
        let reader = DiagnosticsLog(capacity: 10, fileURL: url)
        XCTAssertEqual(reader.snapshot().map(\.message), ["Timed out waiting for transaction response"])
        XCTAssertTrue(reader.snapshot().first?.details.contains("elapsedMs=20030") == true)
    }

    private func temporaryLogURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("diagnostic-\(UUID().uuidString).log")
    }
}
