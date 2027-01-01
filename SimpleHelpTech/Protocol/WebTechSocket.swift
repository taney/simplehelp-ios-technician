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

final class WebTechSocket {
    let url: URL
    let serverURL: URL
    let host: String
    let keychain: KeychainStore
    weak var delegate: WebTechSocketDelegate?

    private(set) var state: WebTechSocketState = .idle
    private var transport: WebSocketTransporting?
    private let transportFactory: (URLRequest) -> WebSocketTransporting
    private var receiveLoopRunning = false
    private var authenticated = false
    private var handshakeSent = false
    private var closedByClient = false
    var sessionToken: String?
    var tokenSource = "none"

    init(
        url: URL,
        serverURL: URL,
        host: String,
        keychain: KeychainStore = KeychainStore(),
        transportFactory: @escaping (URLRequest) -> WebSocketTransporting = { URLSessionWebSocketTransport(request: $0) }
    ) {
        self.url = url
        self.serverURL = serverURL
        self.host = host
        self.keychain = keychain
        self.transportFactory = transportFactory
    }

    func connect(sessionToken: String?, tokenSource: String = "unknown") {
        close()
        self.sessionToken = sessionToken
        self.tokenSource = tokenSource
        handshakeSent = false
        authenticated = false
        closedByClient = false

        let request = WebSocketRequestBuilder.makeRequest(
            websocketURL: url,
            serverURL: serverURL,
            sessionToken: sessionToken
        )
        requestLogging(request)

        let transport = transportFactory(request)
        transport.onOpen = { [weak self] protocolName in
            self?.handleOpen(protocolName)
        }
        transport.onClose = { [weak self] code, reason in
            guard let self, !self.closedByClient else { return }
            self.log("didClose code=\(code) reason=\(reason)")
            self.setState(.closed, "didClose code=\(code) reason=\(reason)")
        }
        transport.onComplete = { [weak self] error in
            guard let self, !self.closedByClient else { return }
            if let error {
                self.log("didComplete error=\(self.describe(error))")
                self.setState(.failed, "didComplete error=\(self.describe(error))")
            } else {
                self.log("didComplete error=none")
                self.setState(.closed, "didComplete error=none")
            }
        }
        self.transport = transport
        transport.resume()
        startReceiveLoop()
        Task { await self.sendHandshake(reason: "resume") }
    }

    func close() {
        closedByClient = true
        transport?.onOpen = nil
        transport?.onClose = nil
        transport?.onComplete = nil
        transport?.cancel()
        transport = nil
        receiveLoopRunning = false
    }

    func sendJSON(_ object: [String: Any]) async throws {
        let text = try JSONDict.string(object)
        try await send(text: text)
        DiagnosticsLog.shared.noteTextFrame(inbound: false)
    }

    func ping() async -> TimeInterval? {
        await transport?.ping()
    }

    private func requestLogging(_ request: URLRequest) {
        let origin = request.value(forHTTPHeaderField: "Origin") ?? ""
        let cookiePresent = request.value(forHTTPHeaderField: "Cookie") != nil
        setState(
            .connecting,
            "Opening \(url.absoluteString) Origin=\(origin) cookieHeader=\(cookiePresent) \(WebSocketRequestBuilder.tokenLogDescription(token: sessionToken, source: tokenSource))"
        )
    }

    private func handleOpen(_ protocolName: String?) {
        log("didOpen protocol=\(protocolName ?? "none")")
        Task { await self.sendHandshake(reason: "didOpen") }
    }

    private func sendHandshake(reason: String) async {
        guard !handshakeSent else { return }
        handshakeSent = true
        let tokenLen = sessionToken?.count ?? 0
        log("sending credentials frame (tokenLen=\(tokenLen)) via \(reason)")
        setState(.handshake, "Authenticating")
        do {
            try await sendJSON(PlaneMultiplexer.handshakePayload(sessionToken: sessionToken))
            log("credentials frame sent")
        } catch {
            handshakeSent = false
            log("credentials send error \(describe(error))")
            setState(.failed, describe(error))
        }
    }

    private func send(text: String) async throws {
        guard let transport else { throw AuthError.transport("WebSocket is not connected.") }
        try await transport.send(text: text)
    }

    private func startReceiveLoop() {
        guard !receiveLoopRunning else { return }
        receiveLoopRunning = true
        Task { await self.receiveLoop() }
    }

    private func receiveLoop() async {
        while let transport {
            do {
                let message = try await transport.receive()
                await handle(message)
            } catch {
                if closedByClient {
                    receiveLoopRunning = false
                    return
                }
                setState(.closed, "Receive failed: \(describe(error))")
                receiveLoopRunning = false
                return
            }
        }
        receiveLoopRunning = false
    }

    private func handle(_ message: WebSocketIncoming) async {
        switch message {
        case .text(let text):
            DiagnosticsLog.shared.noteTextFrame(inbound: true)
            guard let value = try? JSONValue.parse(text) else {
                await MainActor.run { DiagnosticsLog.shared.error("ws", "Invalid JSON frame") }
                return
            }
            await handleJSON(value)
        case .data(let data):
            DiagnosticsLog.shared.noteBinaryFrame()
            if authenticated {
                let delegate = self.delegate
                await MainActor.run {
                    delegate?.socket(self, didReceiveBinary: data)
                }
            }
        }
    }

    private func handleJSON(_ value: JSONValue) async {
        if !authenticated {
            await handleLoginFrame(value)
            return
        }
        if value["transientTechUser"].object != nil {
            handleMetadata(value["transientTechUser"])
            return
        }
        let delegate = self.delegate
        await MainActor.run {
            delegate?.socket(self, didReceiveJSON: value)
        }
    }

    private func handleLoginFrame(_ value: JSONValue) async {
        if value["transientTechUser"].object != nil {
            authenticated = true
            handleMetadata(value["transientTechUser"])
            return
        }

        let code = value["code"].int ?? -1
        log("recv login code=\(code)")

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
            let username = keychain.readCredentials()?.username ?? ""
            let key = keychain.readDeviceKey(server: host, username: username)
            let deviceIDPresent = !keychain.stableDeviceIdentifier().isEmpty
            log("TOTP device token requested; trust token found=\(key != nil) sent=\(key != nil) deviceIDPresent=\(deviceIDPresent)")
            do {
                try await sendJSON(PlaneMultiplexer.rememberedDeviceReply(key: key))
            } catch {
                setState(.failed, describe(error))
            }
        case SHPC.totpTokenSet:
            if let key = value["message"].string, !key.isEmpty {
                let username = keychain.readCredentials()?.username ?? ""
                keychain.saveDeviceKey(key, server: host, username: username)
                _ = keychain.stableDeviceIdentifier()
                log("Saved TOTP device token for server \(host) usernamePresent=\(!username.isEmpty)")
            } else {
                log("TOTP device token set arrived without a key")
            }
            setState(.handshake, "Stored remembered-device token")
        case SHPC.waitForAuthorisation:
            setState(.waitingForApproval, "Waiting for administrator device approval")
        default:
            setState(.failed, "Handshake failed with code \(code)")
            close()
        }
    }

    private func handleMetadata(_ user: JSONValue) {
        authenticated = true
        let username = user["username"].string ?? ""
        log("metadata received (user=\(username))")
        setState(.ready, "Received technician metadata")
        delegate?.socketDidBecomeReady(self, user: user)
    }

    private func setState(_ state: WebTechSocketState, _ detail: String) {
        self.state = state
        log(detail)
        delegate?.socket(self, didChangeState: state, detail: detail)
    }

    private func log(_ message: String) {
        DiagnosticsLog.shared.log("ws", message)
    }

    private func describe(_ error: Error) -> String {
        let nsError = error as NSError
        return "\(error.localizedDescription) [\(nsError.domain) \(nsError.code)]"
    }
}
