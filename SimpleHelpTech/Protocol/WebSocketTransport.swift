import Foundation

enum WebSocketIncoming {
    case text(String)
    case data(Data)
}

enum WebSocketMessageLimit {
    /// URLSession defaults to 1 MB. Multi-monitor screen frames exceed that and abort the socket.
    static let bytes = 64 * 1024 * 1024
}

protocol WebSocketTransporting: AnyObject {
    var onOpen: ((String?) -> Void)? { get set }
    var onClose: ((Int, String) -> Void)? { get set }
    var onComplete: ((Error?) -> Void)? { get set }

    func resume()
    func send(text: String) async throws
    func receive() async throws -> WebSocketIncoming
    func cancel()
    func ping() async -> TimeInterval?
}

extension WebSocketTransporting {
    func ping() async -> TimeInterval? { nil }
}

final class URLSessionWebSocketTransport: NSObject, WebSocketTransporting, URLSessionWebSocketDelegate {
    var onOpen: ((String?) -> Void)?
    var onClose: ((Int, String) -> Void)?
    var onComplete: ((Error?) -> Void)?

    private let request: URLRequest
    private var session: URLSession?
    private var task: URLSessionWebSocketTask?

    init(request: URLRequest) {
        self.request = request
        super.init()
    }

    func resume() {
        let session = CookieSession.makeWebSocketSession(delegate: self)
        self.session = session
        let task = session.webSocketTask(with: request)
        Self.configure(task)
        self.task = task
        DiagnosticsLog.shared.log("ws", "WebSocket maximumMessageSize=\(task.maximumMessageSize)")
        task.resume()
    }

    static func configure(_ task: URLSessionWebSocketTask) {
        task.maximumMessageSize = WebSocketMessageLimit.bytes
    }

    func send(text: String) async throws {
        guard let task else { throw AuthError.transport("WebSocket is not connected.") }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            task.send(.string(text)) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    func receive() async throws -> WebSocketIncoming {
        guard let task else { throw AuthError.transport("WebSocket is not connected.") }
        let message = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URLSessionWebSocketTask.Message, Error>) in
            task.receive { result in
                continuation.resume(with: result)
            }
        }
        switch message {
        case .string(let text):
            return .text(text)
        case .data(let data):
            return .data(data)
        @unknown default:
            throw AuthError.transport("Unsupported WebSocket frame.")
        }
    }

    func ping() async -> TimeInterval? {
        guard let task else { return nil }
        let started = Date()
        let succeeded = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            task.sendPing { error in
                continuation.resume(returning: error == nil)
            }
        }
        guard succeeded else { return nil }
        return Date().timeIntervalSince(started)
    }

    func cancel() {
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        session?.invalidateAndCancel()
        session = nil
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        onOpen?(`protocol`)
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        let reasonText = reason.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        onClose?(closeCode.rawValue, reasonText)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        onComplete?(error)
    }
}
