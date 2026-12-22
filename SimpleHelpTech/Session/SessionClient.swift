import Combine
import Foundation
import UIKit

enum SessionInputMode: String, CaseIterable, Identifiable {
    case trackpad
    case direct
    var id: String { rawValue }
    var title: String { self == .trackpad ? "Trackpad" : "Touch" }
}

@MainActor
final class SessionClient: ObservableObject, WebTechSocketDelegate {
    let launch: SessionLaunch
    private let settings: SettingsStore
    private let auth: AuthClient
    private let urlSession: URLSession
    private let keychain: KeychainStore
    private let transportFactory: (URLRequest) -> WebSocketTransporting
    private var socket: WebTechSocket?
    private var userEnded = false
    private var conv = 0
    private var asyncConv = 0
    private var pending: [Int: CheckedContinuation<JSONValue, Error>] = [:]
    private var setupComplete = false
    private var receivedMachineDetails = false

    @Published var status = "Connecting"
    @Published var machineTitle = ""
    @Published var hostname = ""
    @Published var osName = ""
    @Published var displays: [RemoteDisplay] = []
    @Published var selectedDisplayIndex = 0
    @Published var framebufferImage: UIImage?
    @Published var needsMachinePassword = false
    @Published var machinePasswordError = false
    @Published var rememberedMachinePassword = ""
    private var autoSubmittedMachinePassword = false
    @Published var showTerminal = false
    @Published var splitTerminal = false
    @Published var inputMode: SessionInputMode = .trackpad
    @Published var clipboardText = ""
    @Published var isTerminated = false
    @Published var connectionFailed = false
    @Published var progressLog: [String] = []
    @Published var user: TechUser?

    let framebuffer = Framebuffer()
    let terminal = ANSITerminal()
    var cursor = CGPoint(x: 40, y: 40)
    private var lastMoveLog = Date.distantPast
    private var terminalStarted = false
    private var superKeyLatched = false

    var osKind: RemoteOSKind {
        RemoteOSKind.detect([osName, launch.osHint].joined(separator: " "))
    }

    var selectedDisplay: RemoteDisplay? {
        guard displays.indices.contains(selectedDisplayIndex) else { return displays.first }
        return displays[selectedDisplayIndex]
    }

    init(
        launch: SessionLaunch,
        settings: SettingsStore,
        auth: AuthClient,
        urlSession: URLSession,
        keychain: KeychainStore = KeychainStore(),
        transportFactory: @escaping (URLRequest) -> WebSocketTransporting = { URLSessionWebSocketTransport(request: $0) }
    ) {
        self.launch = launch
        self.settings = settings
        self.auth = auth
        self.urlSession = urlSession
        self.keychain = keychain
        self.transportFactory = transportFactory
        self.machineTitle = launch.title
        self.osName = launch.osHint
        self.rememberedMachinePassword = keychain.readMachinePassword(machineID: launch.targetID) ?? ""
    }

    func connect() {
        disconnect()
        userEnded = false
        isTerminated = false
        connectionFailed = false
        setupComplete = false
        receivedMachineDetails = false
        terminalStarted = false
        superKeyLatched = false
        conv = 0
        pending.removeAll()
        let socket = WebTechSocket(
            url: settings.websocketURL,
            serverURL: settings.normalizedServerURL,
            host: settings.host,
            transportFactory: transportFactory
        )
        socket.delegate = self
        self.socket = socket
        note("Opening session socket for \(launch.title) target=\(launch.targetID)")
        status = "Connecting to \(launch.title)…"
        let token = auth.currentSessionTokenWithSource()
        note("Session token source=\(token.source) length=\(token.token?.count ?? 0)")
        socket.connect(sessionToken: token.token, tokenSource: token.source)
    }

    func disconnect() {
        socket?.delegate = nil
        socket?.close()
        socket = nil
        let outstanding = pending
        pending.removeAll()
        outstanding.values.forEach { $0.resume(throwing: AuthError.transport("Session disconnected.")) }
    }

    func submitMachinePassword(_ password: String, remember: Bool) {
        needsMachinePassword = false
        if remember, settings.rememberMachinePassword, !password.isEmpty {
            keychain.saveMachinePassword(password, machineID: launch.targetID)
            rememberedMachinePassword = password
            note("Saved machine password for \(launch.targetID)")
        } else if !remember {
            keychain.deleteMachinePassword(machineID: launch.targetID)
            rememberedMachinePassword = ""
        }
        Task { try? await sendSession(subplane: 0, payload: ["password": password]) }
    }

    func selectDisplay(_ index: Int) {
        selectedDisplayIndex = index
        guard let display = selectedDisplay else { return }
        framebuffer.resize(width: display.logicalBounds.width, height: display.logicalBounds.height)
        publishFramebuffer()
        Task {
            await requestGrab()
            try? await sendSession(subplane: 1, payload: ["type": SHMsg.screenForceResendAll])
        }
    }

    func sendMouseMove(x: Int, y: Int) {
        let local = clampLocal(x: x, y: y)
        cursor = CGPoint(x: local.x, y: local.y)
        let absolute = absolutePoint(local)
        if Date().timeIntervalSince(lastMoveLog) > 0.25 {
            lastMoveLog = Date()
            DiagnosticsLog.shared.log("mouse", "MOVE canvas=\(local.x),\(local.y) remote=\(absolute.x),\(absolute.y)")
        }
        Task { try? await sendSession(subplane: 0, payload: SessionMessages.mouseMove(x: absolute.x, y: absolute.y)) }
    }

    func sendMouseButton(down: Bool, button: Int, native: Int, x: Int, y: Int) {
        let local = clampLocal(x: x, y: y)
        cursor = CGPoint(x: local.x, y: local.y)
        let absolute = absolutePoint(local)
        let payload = SessionMessages.mouseButton(down: down, button: button, native: native, x: absolute.x, y: absolute.y)
        DiagnosticsLog.shared.log("mouse", "\(down ? "DOWN" : "UP") button=\(button) nativebutton=\(native) remote=\(absolute.x),\(absolute.y)")
        Task { try? await sendSession(subplane: 0, payload: payload) }
    }

    func sendWheel(_ amount: Int) {
        guard amount != 0 else { return }
        DiagnosticsLog.shared.log("mouse", "WHEEL amount=\(amount)")
        Task { try? await sendSession(subplane: 0, payload: SessionMessages.mouseWheel(amount)) }
    }

    func sendMappedKey(_ vk: Int, pressed: Bool, modifier: Int, andRelease: Bool = false) {
        Task { try? await sendSession(subplane: 0, payload: JavaKeyMapper.mappedKeyMessage(javaKeycode: vk, pressed: pressed, modifier: modifier, andRelease: andRelease)) }
    }

    func sendUnicode(_ text: String, modifier: Int = 0) {
        for scalar in text.unicodeScalars {
            let message = JavaKeyMapper.unicodeKeyMessage(codePoint: Int(scalar.value), pressed: true, modifier: modifier, andRelease: true)
            Task { try? await sendSession(subplane: 0, payload: message) }
        }
    }

    func sendCAD() {
        Task {
            let conv = String(asyncConv)
            asyncConv += 1
            let payload = SessionMessages.cad(conv: conv)
            if let text = try? JSONDict.string(PlaneMultiplexer.wrapSession(subplane: 4, payload: payload)) {
                note("CAD outbound \(text)")
            }
            try? await sendSession(subplane: 4, payload: payload)
        }
    }

    func tapSuperKey() {
        let vk = osKind.superKeyCode
        sendMappedKey(vk, pressed: true, modifier: 0, andRelease: true)
        superKeyLatched = false
        note("\(osKind.superKeyLabel) tap javaKeycode=\(vk)")
    }

    func setSuperKeyLatched(_ latched: Bool) {
        let vk = osKind.superKeyCode
        if latched {
            superKeyLatched = true
            sendMappedKey(vk, pressed: true, modifier: 0, andRelease: false)
            note("\(osKind.superKeyLabel) down javaKeycode=\(vk)")
        } else if superKeyLatched {
            sendMappedKey(vk, pressed: false, modifier: 0, andRelease: false)
            superKeyLatched = false
            note("\(osKind.superKeyLabel) up javaKeycode=\(vk)")
        }
    }

    func releaseLatchedSuperKey() {
        if superKeyLatched {
            setSuperKeyLatched(false)
        }
    }

    func openTerminal() {
        showTerminal = true
        startTerminalIfNeeded()
    }

    func sendClipboard(paste: Bool) {
        let text = UIPasteboard.general.string ?? ""
        Task {
            try? await sendSession(subplane: 2, payload: [
                "type": paste ? SHMsg.clipPutStateAndPaste : SHMsg.clipPutState,
                "textContent": text
            ])
        }
    }

    func fetchClipboard() {
        Task { try? await sendSession(subplane: 2, payload: ["type": SHMsg.clipGetState]) }
    }

    func sendTerminal(_ data: String) {
        startTerminalIfNeeded()
        let payload = SessionMessages.terminalCommand(data)
        note("TERMINAL_COMMAND \(data.debugDescription)")
        Task { try? await sendSession(subplane: 5, payload: payload) }
    }

    func resizeTerminal(rows: Int, cols: Int) {
        terminal.resize(rows: rows, cols: cols)
        let payload = SessionMessages.terminalWinSize(rows: terminal.rows, cols: terminal.cols)
        note("TERMINAL_WIN_SIZE rows=\(terminal.rows) cols=\(terminal.cols)")
        Task { try? await sendSession(subplane: 5, payload: payload) }
    }

    func startTerminalIfNeeded() {
        guard setupComplete else { return }
        let shell = osKind.terminalShell
        if !terminalStarted {
            terminalStarted = true
            let payload = SessionMessages.terminalNew(shell: shell)
            note("TERMINAL_NEW shell=\(shell) os=\(osKind.rawValue)")
            Task { try? await sendSession(subplane: 5, payload: payload) }
        }
        resizeTerminal(rows: terminal.rows, cols: terminal.cols)
    }

    func endSession() {
        Task {
            await sendAsync(command: ["type": SHMsg.commandTerminateSession])
            try? await Task.sleep(for: .seconds(1))
            userEnded = true
            disconnect()
            isTerminated = true
        }
    }

    nonisolated func socketDidBecomeReady(_ socket: WebTechSocket, user: JSONValue) {
        Task { @MainActor in
            self.user = TechUser.parse(user)
            self.note("Session metadata ready; sending connectTo for \(self.launch.targetID)")
            self.status = "Connecting to \(self.launch.title)…"
            await self.connectToTarget()
        }
    }

    nonisolated func socket(_ socket: WebTechSocket, didReceiveJSON value: JSONValue) {
        Task { @MainActor in self.handleJSON(value) }
    }

    nonisolated func socket(_ socket: WebTechSocket, didReceiveBinary data: Data) {
        Task { @MainActor in self.handleBinary(data) }
    }

    nonisolated func socket(_ socket: WebTechSocket, didChangeState state: WebTechSocketState, detail: String) {
        Task { @MainActor in
            self.note(detail)
            self.status = detail
            if (state == .closed || state == .failed) && !self.userEnded {
                self.connectionFailed = true
                self.status = "Session connection failed: \(detail)"
            }
        }
    }

    nonisolated func socketDidRequirePasswordReset(_ socket: WebTechSocket) {
        Task { @MainActor in self.status = "Password reset required" }
    }

    private func connectToTarget() async {
        let request: [String: Any]
        if launch.targetID.hasPrefix("SG_") {
            request = ["type": SHMsg.connectToMachine, "machineID": launch.targetID]
        } else {
            request = ["type": SHMsg.connectTo, "connectToID": launch.targetID]
        }
        note("Sending \(request["type"] as? Int ?? 0) for \(launch.targetID)")
        do {
            let response = try await transact(request)
            note("connectTo response type=\(response["type"].int ?? 0)")
            if response["type"].int == SHPC.license {
                connectionFailed = true
                status = response["note"].string ?? "License limit reached"
            } else {
                status = "Waiting for remote desktop…"
            }
        } catch {
            connectionFailed = true
            status = error.localizedDescription
            note("connectTo failed: \(error.localizedDescription)")
        }
    }

    private func transact(_ request: [String: Any]) async throws -> JSONValue {
        guard let socket else { throw AuthError.transport("Session socket is not connected.") }
        let current = conv
        conv += 1
        return try await withCheckedThrowingContinuation { continuation in
            pending[current] = continuation
            Task {
                do {
                    try await socket.sendJSON(PlaneMultiplexer.wrapTransaction(conv: current, request: request))
                } catch {
                    if let pendingContinuation = self.pending.removeValue(forKey: current) {
                        pendingContinuation.resume(throwing: error)
                    }
                }
            }
        }
    }

    private func handleJSON(_ value: JSONValue) {
        guard let envelope = PlaneMultiplexer.parseEnvelope(value) else { return }
        if envelope.plane == SHPlane.techServer, let transaction = PlaneMultiplexer.parsePlane0Response(envelope.payload) {
            pending.removeValue(forKey: transaction.conv)?.resume(returning: transaction.payload)
            return
        }
        if envelope.plane == SHPlane.techNotify {
            handleNotify(envelope.payload)
            return
        }
        if envelope.plane == SHPlane.userConnect {
            handlePlane2(envelope.payload)
        }
    }

    private func handleNotify(_ payload: JSONValue) {
        switch payload["type"].int ?? 0 {
        case SHPC.notifyRemoteUserAccept:
            status = "Waiting for the remote user to accept"
        case SHPC.notifySGUpdating:
            status = "Remote machine is updating"
        default:
            break
        }
    }

    private func handlePlane2(_ payload: JSONValue) {
        if !receivedMachineDetails {
            receivedMachineDetails = true
            note("Machine details received")
            status = "Negotiating remote session…"
            return
        }
        guard let nested = PlaneMultiplexer.parseNestedSession(payload) else { return }
        switch nested.plane {
        case 0: handleSetupOrInput(nested.payload)
        case 1: handleScreen(nested.payload)
        case 2: handleClipboard(nested.payload)
        case 4: handleAsync(nested.payload)
        case 5: handleTerminal(nested.payload)
        default: break
        }
    }

    private func handleSetupOrInput(_ payload: JSONValue) {
        let type = payload["type"].int ?? 0
        if setupComplete { return }
        switch type {
        case SHMsg.socketFirst:
            note("SOCKET_FIRST; sending empty machine password")
            Task { try? await sendSession(subplane: 0, payload: ["password": ""]) }
        case SHMsg.socketFirstMachinePassword, SHMsg.socketBadPassword:
            machinePasswordError = type == SHMsg.socketBadPassword
            if type == SHMsg.socketBadPassword {
                keychain.deleteMachinePassword(machineID: launch.targetID)
                rememberedMachinePassword = ""
                autoSubmittedMachinePassword = false
            }
            if type == SHMsg.socketFirstMachinePassword,
               settings.rememberMachinePassword,
               !autoSubmittedMachinePassword,
               let saved = keychain.readMachinePassword(machineID: launch.targetID),
               !saved.isEmpty {
                autoSubmittedMachinePassword = true
                note("Submitting remembered machine password")
                Task { try? await sendSession(subplane: 0, payload: ["password": saved]) }
                return
            }
            needsMachinePassword = true
            rememberedMachinePassword = keychain.readMachinePassword(machineID: launch.targetID) ?? ""
            status = "Machine password required"
            note(status)
        case SHMsg.socketPasswordOK:
            note("SOCKET_PASSWORDOK")
            Task { await finishSetup() }
        default:
            break
        }
    }

    private func finishSetup() async {
        guard let user else { return }
        try? await sendSession(subplane: 0, payload: user.basicTechUser)
        setupComplete = true
        status = "Connected"
        note("Session setup complete; requesting screen")
        try? await sendSession(subplane: 1, payload: ["type": SHMsg.screenContinuous, "continuousSend": true])
        releaseModifiers()
        startTerminalIfNeeded()
        await sendAsync(command: ["type": SHMsg.commandGetMachineInfo]) { [weak self] response in
            guard let self else { return }
            if let base = response["os"]["base_type"].string, !base.isEmpty {
                self.osName = base
                self.note("Machine info os=\(base)")
            }
        }
    }

    private func handleScreen(_ payload: JSONValue) {
        let type = payload["type"].int ?? 0
        switch type {
        case SHMsg.screenSizePacket:
            displays = DisplayGeometry.parse(payload)
            note("SCREEN_SIZE_PACKET displays=\(displays.count)")
            if selectedDisplayIndex >= displays.count { selectedDisplayIndex = 0 }
            if let display = selectedDisplay {
                framebuffer.resize(width: display.logicalBounds.width, height: display.logicalBounds.height)
                publishFramebuffer()
                Task { await requestGrab() }
            }
        case SHMsg.screenPacketAsPNG:
            drawJSONTile(payload)
        case SHMsg.screenPacketBatch:
            for message in payload["messages"].array ?? [] {
                drawJSONTile(message)
            }
        default:
            break
        }
    }

    private func handleBinary(_ data: Data) {
        do {
            let frame = try SHWBDecoder.decode(data)
            guard let display = selectedDisplay else { return }
            for tile in frame.tiles {
                framebuffer.draw(tile: tile, display: display)
                DiagnosticsLog.shared.tilesDrawn += 1
            }
            publishFramebuffer()
        } catch {
            DiagnosticsLog.shared.error("shwb", String(describing: error))
        }
    }

    private func drawJSONTile(_ payload: JSONValue) {
        guard let display = selectedDisplay else { return }
        let x = payload["x"].int ?? 0
        let y = payload["y"].int ?? 0
        var png = Data()
        if let img = payload["img"].string, let decoded = Data(base64Encoded: img) {
            png = decoded
        }
        guard !png.isEmpty else { return }
        framebuffer.draw(tile: ScreenTile(type: SHMsg.screenPacketAsPNG, x: x, y: y, pngData: png), display: display)
        DiagnosticsLog.shared.tilesDrawn += 1
        publishFramebuffer()
    }

    private func handleClipboard(_ payload: JSONValue) {
        if payload["type"].int == SHMsg.clipGetState, let text = payload["textContent"].string {
            clipboardText = text
            UIPasteboard.general.string = text
        }
    }

    private func handleAsync(_ payload: JSONValue) {
        note("ASYNC inbound type=\(payload["type"].int ?? 0) conv=\(payload["conv"].string ?? "")")
        if payload["type"].int == SHMsg.commandSessionInfo || payload["machineTitle"].string != nil {
            machineTitle = payload["machineTitle"].string ?? machineTitle
            hostname = payload["hostname"].string ?? hostname
            osName = payload["osNameWithBitness"].string ?? osName
            note("SESSION_INFO os=\(osName)")
        }
        if payload["type"].int == SHMsg.waylandCaptureWarning {
            status = "Wayland capture warning"
        }
        if let conv = payload["conv"].string, let command = payload["command"].object {
            asyncHandlers[conv]?(JSONValue.object(command))
            asyncHandlers.removeValue(forKey: conv)
        }
    }

    private var asyncHandlers: [String: (JSONValue) -> Void] = [:]

    private func handleTerminal(_ payload: JSONValue) {
        note("TERMINAL inbound type=\(payload["type"].int ?? 0)")
        if payload["type"].int == SHMsg.terminalOutput {
            let data = payload["data"].string ?? payload["dataString"].string ?? ""
            if !data.isEmpty {
                terminal.feed(data)
            }
        }
    }

    private func requestGrab() async {
        guard let display = selectedDisplay else { return }
        try? await sendSession(subplane: 1, payload: [
            "type": SHMsg.screenGrab,
            "grabArea": [
                "x": display.logicalBounds.x,
                "y": display.logicalBounds.y,
                "width": display.logicalBounds.width,
                "height": display.logicalBounds.height
            ],
            "enc": 3,
            "fil": 53,
            "comp": 100,
            "coldepth": 256,
            "suggested_delay": 0
        ])
    }

    private func sendAsync(command: [String: Any], handler: ((JSONValue) -> Void)? = nil) async {
        let conv = String(asyncConv)
        asyncConv += 1
        if let handler { asyncHandlers[conv] = handler }
        try? await sendSession(subplane: 4, payload: SessionMessages.asyncCommand(conv: conv, command: command))
    }

    private func sendSession(subplane: Int, payload: [String: Any]) async throws {
        try await socket?.sendJSON(PlaneMultiplexer.wrapSession(subplane: subplane, payload: payload))
    }

    private func releaseModifiers() {
        for vk in [JavaKeyMapper.shift, JavaKeyMapper.control, JavaKeyMapper.alt, JavaKeyMapper.meta, JavaKeyMapper.windows] {
            sendMappedKey(vk, pressed: false, modifier: 0)
        }
    }

    private func clampLocal(x: Int, y: Int) -> (x: Int, y: Int) {
        guard let display = selectedDisplay else { return (x, y) }
        let localX = min(max(x, 0), max(display.logicalBounds.width - 1, 0))
        let localY = min(max(y, 0), max(display.logicalBounds.height - 1, 0))
        return (localX, localY)
    }

    private func absolutePoint(_ local: (x: Int, y: Int)) -> (x: Int, y: Int) {
        guard let display = selectedDisplay else { return local }
        return (local.x + display.logicalBounds.x, local.y + display.logicalBounds.y)
    }

    private func publishFramebuffer() {
        if let image = framebuffer.image {
            framebufferImage = UIImage(cgImage: image)
        }
    }

    private func note(_ message: String) {
        progressLog.append(message)
        if progressLog.count > 40 {
            progressLog.removeFirst(progressLog.count - 40)
        }
        DiagnosticsLog.shared.log("session", message)
    }
}
