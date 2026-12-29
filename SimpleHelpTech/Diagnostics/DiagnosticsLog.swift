import Foundation
import UIKit

enum DiagnosticSeverity: String, Codable, CaseIterable {
    case debug
    case info
    case warning
    case error
}

struct DiagnosticEvent: Identifiable, Hashable, Codable {
    var id: UUID
    var date: Date
    var severity: DiagnosticSeverity
    var category: String
    var message: String
    var details: String

    init(
        id: UUID = UUID(),
        date: Date = Date(),
        severity: DiagnosticSeverity = .info,
        category: String,
        message: String,
        details: String = ""
    ) {
        self.id = id
        self.date = date
        self.severity = severity
        self.category = category
        self.message = message
        self.details = details
    }

    var line: String {
        let stamp = DiagnosticFormat.timestamp(date)
        let severityLabel = severity.rawValue.uppercased()
        if details.isEmpty {
            return "\(stamp) \(severityLabel) \(category) \(message)"
        }
        return "\(stamp) \(severityLabel) \(category) \(message) | \(details)"
    }
}

struct DiagnosticHeaderContext: Equatable {
    var appVersion: String
    var build: String
    var systemName: String
    var systemVersion: String
    var deviceModel: String
    var screenBounds: String
    var screenScale: String
    var nativeBounds: String
    var windowBounds: String
    var serverHost: String
    var generatedAt: Date

    func rendered() -> String {
        [
            "SimpleHelp Technician Diagnostic Log",
            "App: v\(appVersion) (build \(build))",
            "System: \(systemName) \(systemVersion)",
            "Device: \(deviceModel)",
            "Screen: bounds=\(screenBounds) scale=\(screenScale) native=\(nativeBounds)",
            "Window: \(windowBounds)",
            "Server: \(serverHost)",
            "Generated: \(DiagnosticFormat.timestamp(generatedAt))",
            "Credentials, passwords, session tokens, and auth headers are omitted."
        ].joined(separator: "\n")
    }
}

enum DiagnosticFormat {
    static func timestamp(_ date: Date) -> String {
        formatter.string(from: date)
    }

    private static let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()
}

enum DiagnosticRedaction {
    static func redact(_ text: String) -> String {
        var value = text
        for pattern in patterns {
            value = pattern.regex.stringByReplacingMatches(
                in: value,
                range: NSRange(value.startIndex..., in: value),
                withTemplate: pattern.template
            )
        }
        return value
    }

    private static let patterns: [(regex: NSRegularExpression, template: String)] = {
        let specs: [(String, String)] = [
            (#"(?i)(password|passwd|pwd|machinePassword)\s*[:=]\s*([^\s,;]+)"#, "$1=[redacted]"),
            (#"(?i)(sessionToken64|sessionToken|accessToken|refreshToken|api[_-]?token|token)\s*[:=]\s*([^\s,;]+)"#, "$1=[redacted]"),
            (#"(?i)(authorization|cookie|set-cookie)\s*[:=]\s*([^\r\n]+)"#, "$1=[redacted]"),
            (#"(?i)bearer\s+[A-Za-z0-9._\-+/=]+"#, "Bearer [redacted]"),
            (#"(?i)(secret|clientSecret)\s*[:=]\s*([^\s,;]+)"#, "$1=[redacted]")
        ]
        return specs.compactMap { pattern, template in
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
            return (regex, template)
        }
    }()
}

enum DiagnosticDeviceInfo {
    @MainActor
    static func header(serverHost: String, now: Date = Date()) -> DiagnosticHeaderContext {
        let screen = UIScreen.main
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
        let windowBounds = window?.bounds ?? screen.bounds
        return DiagnosticHeaderContext(
            appVersion: AppVersion.marketing,
            build: AppVersion.build,
            systemName: UIDevice.current.systemName,
            systemVersion: UIDevice.current.systemVersion,
            deviceModel: modelIdentifier(),
            screenBounds: describe(screen.bounds),
            screenScale: String(format: "%.2f", screen.scale),
            nativeBounds: describe(screen.nativeBounds),
            windowBounds: describe(windowBounds),
            serverHost: sanitizedHost(serverHost),
            generatedAt: now
        )
    }

    static func sanitizedHost(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "unknown" }
        if let url = URL(string: trimmed.contains("://") ? trimmed : "https://\(trimmed)"), let host = url.host {
            if let port = url.port {
                return "\(host):\(port)"
            }
            return host
        }
        return DiagnosticRedaction.redact(trimmed)
    }

    private static func describe(_ rect: CGRect) -> String {
        "\(Int(rect.origin.x.rounded())),\(Int(rect.origin.y.rounded())) \(Int(rect.width.rounded()))x\(Int(rect.height.rounded()))"
    }

    private static func modelIdentifier() -> String {
        var system = utsname()
        uname(&system)
        let identifier = withUnsafePointer(to: &system.machine) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
        let name = UIDevice.current.model
        if identifier.isEmpty || identifier == name {
            return name
        }
        return "\(name) (\(identifier))"
    }
}

/// Thread-safe ring buffer. UI reads snapshots; writers may come from any thread.
final class DiagnosticsLog: @unchecked Sendable {
    static let shared = DiagnosticsLog()
    static let defaultCapacity = 3000

    private let lock = NSLock()
    private let capacity: Int
    private let fileURL: URL?
    private var events: [DiagnosticEvent] = []
    private var writesSinceRewrite = 0
    private var cachedHeader: DiagnosticHeaderContext?
    private var serverHost = "unknown"

    private(set) var textFramesIn = 0
    private(set) var textFramesOut = 0
    private(set) var binaryFramesIn = 0
    private(set) var tilesDrawn = 0
    private(set) var lastError: String?

    init(capacity: Int = DiagnosticsLog.defaultCapacity, fileURL: URL? = DiagnosticsLog.defaultFileURL()) {
        self.capacity = max(capacity, 1)
        self.fileURL = fileURL
        loadFromDisk()
        observeLifecycleFlush()
    }

    private func observeLifecycleFlush() {
        let names: [Notification.Name] = [
            UIApplication.willResignActiveNotification,
            UIApplication.didEnterBackgroundNotification,
            UIApplication.willTerminateNotification
        ]
        for name in names {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.flushPendingWrites()
            }
        }
    }

    static func defaultFileURL() -> URL? {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        guard let root else { return nil }
        let directory = root.appendingPathComponent("Diagnostics", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("simplehelp-tech.log")
    }

    func setServerHost(_ host: String) {
        lock.lock()
        serverHost = DiagnosticDeviceInfo.sanitizedHost(host)
        lock.unlock()
    }

    func updateHeader(_ header: DiagnosticHeaderContext) {
        lock.lock()
        cachedHeader = header
        serverHost = header.serverHost
        lock.unlock()
    }

    func log(_ category: String, _ message: String) {
        append(severity: .info, category: category, message: message, details: "")
    }

    func log(
        _ category: String,
        _ message: String,
        severity: DiagnosticSeverity,
        details: String = ""
    ) {
        append(severity: severity, category: category, message: message, details: details)
    }

    func warning(_ category: String, _ message: String, details: String = "") {
        append(severity: .warning, category: category, message: message, details: details)
    }

    func error(_ category: String, _ message: String) {
        let redacted = DiagnosticRedaction.redact(message)
        lock.lock()
        lastError = redacted
        lock.unlock()
        append(severity: .error, category: category, message: redacted, details: "")
    }

    func noteTextFrame(inbound: Bool) {
        lock.lock()
        if inbound {
            textFramesIn += 1
        } else {
            textFramesOut += 1
        }
        lock.unlock()
    }

    func noteBinaryFrame() {
        lock.lock()
        binaryFramesIn += 1
        lock.unlock()
    }

    func noteTileDrawn() {
        lock.lock()
        tilesDrawn += 1
        lock.unlock()
    }

    func snapshot() -> [DiagnosticEvent] {
        lock.lock()
        defer { lock.unlock() }
        return events
    }

    func categories() -> [String] {
        Array(Set(snapshot().map(\.category))).sorted()
    }

    func counters() -> (textIn: Int, textOut: Int, binaryIn: Int, tiles: Int, lastError: String?) {
        lock.lock()
        defer { lock.unlock() }
        return (textFramesIn, textFramesOut, binaryFramesIn, tilesDrawn, lastError)
    }

    func exportText(header: DiagnosticHeaderContext? = nil) -> String {
        flushPendingWrites()
        lock.lock()
        let host = serverHost
        let cached = cachedHeader
        let lines = events.map(\.line)
        lock.unlock()
        let context = header ?? cached ?? DiagnosticHeaderContext(
            appVersion: AppVersion.marketing,
            build: AppVersion.build,
            systemName: "iOS",
            systemVersion: "unknown",
            deviceModel: "unknown",
            screenBounds: "unknown",
            screenScale: "unknown",
            nativeBounds: "unknown",
            windowBounds: "unknown",
            serverHost: host,
            generatedAt: Date()
        )
        var output = context.rendered()
        output += "\nLines: \(lines.count)\n---\n"
        output += lines.joined(separator: "\n")
        if !lines.isEmpty {
            output += "\n"
        }
        return DiagnosticRedaction.redact(output)
    }

    func copyLineCount() -> Int {
        snapshot().count
    }

    func clear() {
        lock.lock()
        events.removeAll()
        lastError = nil
        writesSinceRewrite = 0
        pendingFileData.removeAll(keepingCapacity: true)
        lock.unlock()
        rewriteFile()
        log("diagnostics", "Diagnostic log cleared")
    }

    private func append(severity: DiagnosticSeverity, category: String, message: String, details: String) {
        let event = DiagnosticEvent(
            severity: severity,
            category: DiagnosticRedaction.redact(category),
            message: DiagnosticRedaction.redact(message),
            details: DiagnosticRedaction.redact(details)
        )
        lock.lock()
        events.append(event)
        if events.count > capacity {
            events.removeFirst(events.count - capacity)
        }
        writesSinceRewrite += 1
        let shouldRewrite = writesSinceRewrite >= 200
        if shouldRewrite {
            writesSinceRewrite = 0
        }
        let flushNow = severity == .warning || severity == .error
        if shouldRewrite {
            pendingFileData.removeAll(keepingCapacity: true)
            lock.unlock()
            rewriteFile()
        } else if let data = encodedLine(event) {
            pendingFileData.append(data)
            let shouldFlush = flushNow || pendingFileData.count >= 4_096
            lock.unlock()
            if shouldFlush {
                flushPendingFileData()
            }
        } else {
            lock.unlock()
        }
    }

    func flushPendingWrites() {
        lock.lock()
        flushPendingFileDataLocked()
        lock.unlock()
    }

    private var pendingFileData = Data()

    private func flushPendingFileData() {
        lock.lock()
        flushPendingFileDataLocked()
        lock.unlock()
    }

    private func flushPendingFileDataLocked() {
        guard let fileURL, !pendingFileData.isEmpty else { return }
        let data = pendingFileData
        pendingFileData.removeAll(keepingCapacity: true)
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            FileManager.default.createFile(atPath: fileURL.path, contents: data)
            return
        }
        guard let handle = try? FileHandle(forWritingTo: fileURL) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
    }

    private func rewriteFile() {
        guard let fileURL else { return }
        let lines = snapshot().compactMap(encodedLine)
        var data = Data()
        for line in lines {
            data.append(line)
        }
        try? data.write(to: fileURL, options: .atomic)
    }

    private func loadFromDisk() {
        guard let fileURL, let data = try? Data(contentsOf: fileURL), !data.isEmpty else { return }
        let text = String(decoding: data, as: UTF8.self)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom(Self.decodeDate)
        var loaded: [DiagnosticEvent] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let lineData = line.data(using: .utf8),
                  let event = try? decoder.decode(DiagnosticEvent.self, from: lineData) else { continue }
            loaded.append(event)
        }
        if loaded.count > capacity {
            loaded.removeFirst(loaded.count - capacity)
        }
        events = loaded
    }

    private static func encodeDate(_ date: Date, encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(DiagnosticFormat.timestamp(date))
    }

    private static func decodeDate(_ decoder: Decoder) throws -> Date {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        if let date = fractionalParser.date(from: raw) ?? wholeParser.date(from: raw) {
            return date
        }
        throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid diagnostic timestamp")
    }

    private static let fractionalParser: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let wholeParser: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private func encodedLine(_ event: DiagnosticEvent) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom(Self.encodeDate)
        encoder.outputFormatting = [.sortedKeys]
        guard var data = try? encoder.encode(event) else { return nil }
        data.append(0x0A)
        return data
    }
}
