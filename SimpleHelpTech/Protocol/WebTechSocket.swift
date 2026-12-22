import Foundation

enum WebTechSocketState: String {
    case idle
    case connecting
    case handshake
    case waitingForDeviceKey
    case waitingForApproval
    case ready
    case closed
    case failed
}

protocol WebTechSocketDelegate: AnyObject {
    func socketDidBecomeReady(_ socket: WebTechSocket, user: JSONValue)
    func socket(_ socket: WebTechSocket, didReceiveJSON value: JSONValue)
    func socket(_ socket: WebTechSocket, didReceiveBinary data: Data)
    func socket(_ socket: WebTechSocket, didChangeState state: WebTechSocketState, detail: String)
    func socketDidRequirePasswordReset(_ socket: WebTechSocket)
}

final class WebTechSocket: NSObject, URLSessionWebSocketDelegate {
    let url: URL
    let session: URLSession
    let host: String
    let keychain: KeychainStore
    weak var delegate: WebTechSocketDelegate?

    private(set) var state: WebTechSocketState = .idle
    private var task: URLSessionWebSocketTask?
    private var receiveLoopRunning = false
    private var authenticated = false
    var sessionToken: String?

    init(url: URL, session: URLSession, host: String, keychain: KeychainStore = KeychainStore()) {
        self.url = url
        self.session = session
        self.host = host
        self.keychain = keychain
        super.init()
    }

    func connect(sessionToken: String?) {
        self.sessionToken = sessionToken
        setState(.connecting, "Opening \(url.absoluteString)")
        let task = session.webSocketTask(with: url)
        self.task = task
        task.resume()
        startReceiveLoop()
        Task { await self.sendHandshake() }
    }

    func close() {
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        setState(.closed, "Socket closed")
    }

    func sendJSON(_ object: [String: Any]) async throws {
        let text = try JSONDict.string(object)
        try await send(text: text)
        await MainActor.run {
            DiagnosticsLog.shared.textFramesOut += 1
        }
    }

    private func sendHandshake() async {
        setState(.handshake, "Sending cookie handshake")
        do {
            try await sendJSON(PlaneMultiplexer.handshakePayload(sessionToken: sessionToken))
        } catch {
            setState(.failed, error.localizedDescription)
        }
    }

    private func send(text: String) async throws {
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

    private func startReceiveLoop() {
        guard !receiveLoopRunning else { return }
        receiveLoopRunning = true
        Task { await self.receiveLoop() }
    }

    private func receiveLoop() async {
        while let task {
            do {
                let message = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URLSessionWebSocketTask.Message, Error>) in
                    task.receive { result in
                        continuation.resume(with: result)
                    }
                }
                await handle(message)
            } catch {
                setState(.closed, error.localizedDescription)
                receiveLoopRunning = false
                return
            }
        }
        receiveLoopRunning = false
    }

    private func handle(_ message: URLSessionWebSocketTask.Message) async {
        switch message {
        case .string(let text):
            await MainActor.run { DiagnosticsLog.shared.textFramesIn += 1 }
            guard let value = try? JSONValue.parse(text) else {
                await MainActor.run { DiagnosticsLog.shared.error("ws", "Invalid JSON frame") }
                return
            }
            await handleJSON(value)
        case .data(let data):
            await MainActor.run { DiagnosticsLog.shared.binaryFramesIn += 1 }
            if authenticated {
                delegate?.socket(self, didReceiveBinary: data)
            }
        @unknown default:
            break
        }
    }

    private func handleJSON(_ value: JSONValue) async {
        if !authenticated {
            await handleLoginFrame(value)
            return
        }
        if value["transientTechUser"].object != nil {
            setState(.ready, "Received technician metadata")
            delegate?.socketDidBecomeReady(self, user: value["transientTechUser"])
            return
        }
        delegate?.socket(self, didReceiveJSON: value)
    }

    private func handleLoginFrame(_ value: JSONValue) async {
        if value["transientTechUser"].object != nil {
            authenticated = true
            setState(.ready, "Received technician metadata")
            delegate?.socketDidBecomeReady(self, user: value["transientTechUser"])
            return
        }

        let code = value["code"].int ?? -1
        await MainActor.run {
            DiagnosticsLog.shared.log("handshake", "Login reply code \(code)")
        }

        switch code {
        case SHPC.ok:
            authenticated = true
            setState(.handshake, "Authenticated, waiting for metadata")
        case SHPC.okPasswordChange:
            setState(.failed, "Password reset required")
            delegate?.socketDidRequirePasswordReset(self)
            close()
        case SHPC.totpTokenRequest:
            setState(.waitingForDeviceKey, "Remembered-device token requested")
            let key = keychain.readDeviceKey(host: host)
            do {
                try await sendJSON(PlaneMultiplexer.rememberedDeviceReply(key: key))
            } catch {
                setState(.failed, error.localizedDescription)
            }
        case SHPC.totpTokenSet:
            if let key = value["message"].string {
                keychain.saveDeviceKey(key, host: host)
            }
            setState(.handshake, "Stored remembered-device token")
        case SHPC.waitForAuthorisation:
            setState(.waitingForApproval, "Waiting for administrator device approval")
        default:
            setState(.failed, "Handshake failed with code \(code)")
            close()
        }
    }

    private func setState(_ state: WebTechSocketState, _ detail: String) {
        self.state = state
        Task { @MainActor in
            DiagnosticsLog.shared.log("ws", "\(state.rawValue): \(detail)")
        }
        delegate?.socket(self, didChangeState: state, detail: detail)
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        setState(.handshake, "WebSocket opened")
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        setState(.closed, "WebSocket closed (\(closeCode.rawValue))")
    }
}
