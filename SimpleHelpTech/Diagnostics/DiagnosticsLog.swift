import Foundation
import Observation

struct DiagnosticEvent: Identifiable, Hashable {
    let id = UUID()
    let date: Date
    let category: String
    let message: String
}

@MainActor
@Observable
final class DiagnosticsLog {
    static let shared = DiagnosticsLog()

    var events: [DiagnosticEvent] = []
    var textFramesIn = 0
    var textFramesOut = 0
    var binaryFramesIn = 0
    var tilesDrawn = 0
    var lastError: String?

    func log(_ category: String, _ message: String) {
        events.append(DiagnosticEvent(date: Date(), category: category, message: message))
        if events.count > 400 {
            events.removeFirst(events.count - 400)
        }
    }

    func error(_ category: String, _ message: String) {
        lastError = message
        log(category, "ERROR \(message)")
    }
}
