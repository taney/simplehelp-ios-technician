import Foundation

@MainActor
final class ConsoleClient: WebTechSocketDelegate {
    private let settings: SettingsStore
    private let auth: AuthClient
    private let urlSession: URLSession
    private let transportFactory: (URLRequest) -> WebSocketTransporting
    private var socket: WebTechSocket?
    private var conv = 0
    private var pending: [Int: CheckedContinuation<JSONValue, Error>] = [:]
    private var expectingLifecycleDisconnect = false

    var user: TechUser?
    var machines: [RemoteMachine] = []
    var customers: [SupportCustomer] = []
    var sessions: [SupportSessionInfo] = []
    var connectionDetail = "Disconnected"
    var isReady = false
    var isReconnecting = false
    var isPaused = false
    var lastError: String?
    var onChange: (() -> Void)?

    init(
        settings: SettingsStore,
        auth: AuthClient,
        urlSession: URLSession,
        transportFactory: @escaping (URLRequest) -> WebSocketTransporting = { URLSessionWebSocketTransport(request: $0) }
    ) {
        self.settings = settings
        self.auth = auth
        self.urlSession = urlSession
        self.transportFactory = transportFactory
    }

    func retry() {
        expectingLifecycleDisconnect = false
        isPaused = false
        isReconnecting = true
        lastError = nil
        connectionDetail = "Retrying console connection"
        notify()
        connect()
    }

    func noteLifecyclePause() {
        expectingLifecycleDisconnect = true
        DiagnosticsLog.shared.log("console", "Scene inactive; treating socket abort as expected")
    }

    func clearLifecyclePause() {
        expectingLifecycleDisconnect = false
        isPaused = false
    }

    func suspendForBackground() {
        expectingLifecycleDisconnect = true
        isPaused = true
        isReconnecting = false
        lastError = nil
        isReady = false
        connectionDetail = machines.isEmpty ? "Console paused" : "Console paused · \(machines.count) machines"
        DiagnosticsLog.shared.log("console", "Suspending console socket for background")
        notify()
        closeSocket(keepLists: true)
    }

    func resumeAfterForeground() {
        expectingLifecycleDisconnect = false
        isPaused = false
        lastError = nil
        if isReady {
            notify()
            return
        }
        isReconnecting = true
        connectionDetail = machines.isEmpty ? "Reconnecting console" : "Reconnecting · \(machines.count) machines"
        DiagnosticsLog.shared.log("console", "Foreground reconnect starting")
        notify()
        connect()
    }

    func connect() {
        closeSocket(keepLists: true)
        expectingLifecycleDisconnect = false
        let socket = WebTechSocket(
            url: settings.websocketURL,
            serverURL: settings.normalizedServerURL,
            host: settings.host,
            transportFactory: transportFactory
        )
        socket.delegate = self
        self.socket = socket
        let token = auth.currentSessionTokenWithSource()
        socket.connect(sessionToken: token.token, tokenSource: token.source)
    }

    func disconnect() {
        expectingLifecycleDisconnect = false
        isPaused = false
        isReconnecting = false
        closeSocket(keepLists: false)
        isReady = false
        connectionDetail = "Disconnected"
    }

    private func closeSocket(keepLists: Bool) {
        socket?.delegate = nil
        socket?.close()
        socket = nil
        isReady = false
        let outstanding = pending
        pending.removeAll()
        outstanding.values.forEach { $0.resume(throwing: AuthError.transport("Console disconnected.")) }
        if !keepLists {
            machines = []
            customers = []
            sessions = []
        }
    }

    func refreshAll() async {
        guard isReady else { return }
        async let machines: Void = reloadMachines()
        async let queue: Void = reloadQueue()
        async let sessions: Void = reloadSessions()
        _ = await (machines, queue, sessions)
    }

    func reloadMachines() async {
        guard user?.canViewMachineList != false else { return }
        do {
            let payload = try await transact(["type": SHMsg.getMachineList])
            machines = (payload["machines"].array ?? []).compactMap(RemoteMachine.parse)
            connectionDetail = "Loaded \(machines.count) machines"
            notify()
        } catch {
            DiagnosticsLog.shared.error("console", error.localizedDescription)
        }
    }

    func reloadQueue() async {
        guard user?.canRemoteSupport != false else { return }
        do {
            let payload = try await transact(["type": SHMsg.getCustomerList])
            customers = (payload["customers"].array ?? []).compactMap(SupportCustomer.parse)
            notify()
        } catch {
            DiagnosticsLog.shared.error("console", error.localizedDescription)
        }
    }

    func reloadSessions() async {
        guard user?.canRemoteSupport != false else { return }
        do {
            let payload = try await transact(["type": SHMsg.getCustomerSessionsList])
            sessions = (payload["sessions"].array ?? []).compactMap(SupportSessionInfo.parse)
            notify()
        } catch {
            DiagnosticsLog.shared.error("console", error.localizedDescription)
        }
    }

    func endSupportSession(_ sessionID: String) async {
        do {
            _ = try await transact(["type": SHMsg.kill, "id": sessionID])
            await reloadSessions()
        } catch {
            DiagnosticsLog.shared.error("console", error.localizedDescription)
        }
    }

    func transact(_ request: [String: Any]) async throws -> JSONValue {
        guard let socket else { throw AuthError.transport("Console socket is not connected.") }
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

    nonisolated func socketDidBecomeReady(_ socket: WebTechSocket, user: JSONValue) {
        Task { @MainActor in
            self.user = TechUser.parse(user)
            self.isReady = true
            self.isReconnecting = false
            self.isPaused = false
            self.lastError = nil
            self.expectingLifecycleDisconnect = false
            self.connectionDetail = "Loading machines"
            self.notify()
            await self.refreshAll()
        }
    }

    nonisolated func socket(_ socket: WebTechSocket, didReceiveJSON value: JSONValue) {
        Task { @MainActor in
            self.handleJSON(value)
        }
    }

    nonisolated func socket(_ socket: WebTechSocket, didReceiveBinary data: Data) {}

    nonisolated func socket(_ socket: WebTechSocket, didChangeState state: WebTechSocketState, detail: String) {
        Task { @MainActor in
            if (state == .closed || state == .failed) && (self.expectingLifecycleDisconnect || self.isPaused || ConnectionLifecycle.isBackgroundAbort(detail)) {
                self.isReady = false
                self.isReconnecting = false
                if self.isPaused || self.expectingLifecycleDisconnect {
                    self.connectionDetail = self.machines.isEmpty ? "Console paused" : "Console paused · \(self.machines.count) machines"
                    self.lastError = nil
                    DiagnosticsLog.shared.log("console", "Ignored lifecycle disconnect: \(detail)")
                    self.notify()
                    return
                }
            }
            self.connectionDetail = detail
            if state == .closed || state == .failed {
                self.isReady = false
                self.isReconnecting = false
                self.lastError = detail
            }
            self.notify()
        }
    }

    nonisolated func socketDidRequirePasswordReset(_ socket: WebTechSocket) {
        Task { @MainActor in
            self.connectionDetail = "Password reset required"
            self.notify()
        }
    }

    private func handleJSON(_ value: JSONValue) {
        guard let envelope = PlaneMultiplexer.parseEnvelope(value) else { return }
        if envelope.plane == SHPlane.techServer, let transaction = PlaneMultiplexer.parsePlane0Response(envelope.payload) {
            if let continuation = pending.removeValue(forKey: transaction.conv) {
                continuation.resume(returning: transaction.payload)
            }
            return
        }
        if envelope.plane == SHPlane.techNotify {
            handleNotification(envelope.payload)
        }
    }

    private func handleNotification(_ payload: JSONValue) {
        let type = payload["type"].int ?? 0
        if type == SHPC.notifyBatch {
            for message in payload["messages"].array ?? [] {
                handleNotification(message)
            }
            return
        }
        switch type {
        case SHPC.notifyListChanged:
            Task { await reloadQueue() }
        case SHPC.notifyCustomerLiveChanged:
            Task { await reloadSessions() }
        case SHPC.notifyMachineAdded, SHPC.notifyMachineOnline, SHPC.notifyMachineOffline,
             SHPC.notifyMachineDataChanged, SHPC.notifyMachineFilterableChanged:
            if let machine = RemoteMachine.parse(payload["machine"]) {
                if let index = machines.firstIndex(where: { $0.machineID == machine.machineID }) {
                    machines[index] = machine
                } else {
                    machines.append(machine)
                }
                notify()
            } else {
                Task { await reloadMachines() }
            }
        case SHPC.notifyMachineRemoved:
            if let machine = RemoteMachine.parse(payload["machine"]) {
                machines.removeAll { $0.machineID == machine.machineID }
                notify()
            }
        case SHPC.notifyMachineRemovedByID:
            if let machineID = payload["machine"].string {
                machines.removeAll { $0.machineID == machineID }
                notify()
            }
        default:
            break
        }
    }

    private func notify() {
        onChange?()
    }
}
