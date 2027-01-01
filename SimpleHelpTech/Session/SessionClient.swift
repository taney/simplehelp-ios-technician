import Combine
import Foundation
import UIKit

enum SessionInputMode: String, CaseIterable, Identifiable {
    case trackpad
    case direct
    var id: String { rawValue }
    var title: String { self == .trackpad ? "Trackpad" : "Touch" }
}

private enum PendingScreenFrame {
    case binary(Data)
    case jsonTile(JSONValue)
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
    private var connectGeneration = 0
    private var connectToTimeoutTask: Task<Void, Never>?
    private var setupTimeoutTask: Task<Void, Never>?
    private var waitingForRemoteAccept = false
    private let connectToTimeout: TimeInterval
    private let setupTimeout: TimeInterval
    private let automaticRetryLimit: Int
    private let usesAdaptiveConnectTimeout: Bool
    private let connectWaitCeiling: TimeInterval
    private let firstFrameTimeout: TimeInterval
    private let clock: SessionClock
    private var firstFrameWatchdogTask: Task<Void, Never>?
    private var firstFrameRetriesUsed = 0
    private var tilesDrawnSinceConnect = 0
    private var pendingEarlyFrames: [PendingScreenFrame] = []
    private var earlyFramesDropped = 0
    private var binaryFramesReceived = 0
    private var lastConnectInboundAt: Date?
    private var connectPaused = false
    private var retryPending = false
    private var connectProgressTask: Task<Void, Never>?
    private var didEvaluateInitialQuality = false
    private var connectInFlight = false
    private var lastReadyAt: Date?
    @Published var isReconnecting = false
    private var connectTimeoutStartedAt: Date?
    private var connectTimeoutDuration: TimeInterval = 0
    private var setupWatchdogStartedAt: Date?
    private var setupWatchdogDuration: TimeInterval = 0
    private var firstFrameWatchdogStartedAt: Date?
    private var firstFrameWatchdogDuration: TimeInterval = 0
    private var pausedConnectRemaining: TimeInterval?
    private var pausedSetupRemaining: TimeInterval?
    private var pausedFirstFrameRemaining: TimeInterval?
    private var connectToSentAt: Date?
    private var handshakeStartedAt: Date?
    private var serverLatencyMs: Int?
    private var activeConnectTimeout: TimeInterval = SessionConnectPolicy.connectToTimeout
    private var automaticRetriesUsed = 0
    private var retryTask: Task<Void, Never>?
    private var automaticChecksPaused = false
    private var linkCounters = SessionLinkCounters()
    private var pendingAutoQuality: SessionQuality?
    private var pendingAutoQualityCount = 0
    private var lastAutoSwitchAt = Date.distantPast
    private var lastAutoEvaluationAt = Date.distantPast
    private var didSendInitialPing = false

    @Published var status = "Connecting"
    @Published var machineTitle = ""
    @Published var hostname = ""
    @Published var osName = ""
    @Published var displays: [RemoteDisplay] = []
    @Published var selectedDisplayIndex = 0
    @Published var monitorChoice: MonitorChoice = .display(0)
    @Published var monitorSwitchGeneration = 0
    @Published var quality: SessionQuality = SessionQuality.load()
    @Published var effectiveQuality: SessionQuality = SessionQuality.load().grabQuality
    let live = SessionLiveState()
    var performance: SessionPerformance {
        get { live.performance }
        set { live.performance = newValue }
    }
    var framebufferImage: UIImage? {
        get { live.framebufferImage }
        set { live.framebufferImage = newValue }
    }
    @Published var needsMachinePassword = false
    @Published var machinePasswordError = false
    @Published var rememberedMachinePassword = ""
    private var autoSubmittedMachinePassword = false
    @Published var showTerminal = false
    @Published var splitTerminal = false
    @Published var layoutMode: SessionLayoutMode = .desktop
    @Published var inputMode: SessionInputMode = .trackpad
    @Published var isViewOnly = false
    var cursor: CGPoint {
        get { live.cursor }
        set { live.cursor = newValue }
    }
    private var tilesDrawnSinceSwitch = 0
    @Published var terminalBytesReceived = 0
    @Published var terminalShell = 0
    @Published var cadStatus = ""
    @Published var rebootStatus = ""
    @Published var fileTransfer = FileTransferState()
    private var downloadBuffer = Data()
    private var downloadName = "download.bin"
    @Published var clipboardText = ""
    @Published var isTerminated = false
    @Published var connectionFailed = false
    @Published var isSessionReady = false
    @Published var progressLog: [String] = []
    @Published var user: TechUser?

    let framebuffer = Framebuffer()
    let terminal = ANSITerminal()
    let viewportMemory = MonitorViewportMemory()
    private let mouseSender = MouseSendSerializer()
    private var lastMoveLog = Date.distantPast
    private var lastFramebufferPublish = Date.distantPast
    private var pendingFramebufferPublish = false
    private var pendingMouseMove: [String: Any]?
    private var mouseMoveFlushScheduled = false
    private var lastFrameArrival = Date.distantPast
    private var lastPerfLog = Date.distantPast
    private var tilesSincePerfLog = 0
    private var drawMillisecondsSincePerfLog = 0.0
    private var publishMillisecondsSincePerfLog = 0.0
    private var terminalStarted = false
    private var superKeyLatched = false

    var osKind: RemoteOSKind {
        RemoteOSKind.detect([osName, launch.osHint].joined(separator: " "))
    }

    var selectedDisplay: RemoteDisplay? {
        DisplayGeometry.display(for: monitorChoice, in: displays)
    }

    var monitorChoices: [MonitorChoice] {
        guard displays.count > 1 else { return displays.isEmpty ? [] : [.display(0)] }
        return displays.map { .display($0.index) } + [.all]
    }

    init(
        launch: SessionLaunch,
        settings: SettingsStore,
        auth: AuthClient,
        urlSession: URLSession,
        keychain: KeychainStore = KeychainStore(),
        transportFactory: @escaping (URLRequest) -> WebSocketTransporting = { URLSessionWebSocketTransport(request: $0) },
        connectToTimeout: TimeInterval = SessionConnectPolicy.connectToTimeout,
        setupTimeout: TimeInterval = SessionConnectPolicy.setupTimeout,
        automaticRetryLimit: Int = SessionAutoPolicy.automaticRetryLimit,
        connectWaitCeiling: TimeInterval? = nil,
        firstFrameTimeout: TimeInterval = SessionConnectPolicy.firstFrameWait,
        clock: SessionClock = SystemSessionClock()
    ) {
        self.launch = launch
        self.settings = settings
        self.auth = auth
        self.urlSession = urlSession
        self.keychain = keychain
        self.transportFactory = transportFactory
        self.connectToTimeout = connectToTimeout
        self.setupTimeout = setupTimeout
        self.automaticRetryLimit = automaticRetryLimit
        self.usesAdaptiveConnectTimeout = connectToTimeout == SessionConnectPolicy.connectToTimeout
        self.connectWaitCeiling = connectWaitCeiling
            ?? (connectToTimeout == SessionConnectPolicy.connectToTimeout
                ? SessionAutoPolicy.maximumConnectTimeout
                : connectToTimeout)
        self.firstFrameTimeout = firstFrameTimeout
        self.clock = clock
        self.machineTitle = launch.title
        self.osName = launch.osHint
        self.rememberedMachinePassword = keychain.readMachinePassword(machineID: launch.targetID) ?? ""
        self.quality = SessionQuality.load()
        self.effectiveQuality = self.quality.grabQuality
        self.isViewOnly = launch.viewOnly
        DiagnosticsLog.shared.log(
            "input",
            "Session start viewOnly=\(launch.viewOnly)",
            severity: .info,
            details: "target=\(launch.targetID)"
        )
    }

    func applyLaunchViewOnly(_ enabled: Bool) {
        guard isViewOnly != enabled else { return }
        setViewOnly(enabled)
    }

    func setViewOnly(_ enabled: Bool) {
        if enabled {
            releaseLatchedSuperKey()
        }
        isViewOnly = enabled
        DiagnosticsLog.shared.log(
            "input",
            enabled ? "View-only enabled" : "View-only disabled",
            severity: .info,
            details: "monitor=\(monitorChoice.pillTitle)"
        )
        note(enabled ? "View-only enabled" : "View-only disabled")
    }

    func refreshDisplays() {
        note("Refresh displays; requesting SCREEN_FORCE_RESEND_ALL")
        Task { try? await sendSession(subplane: 1, payload: ["type": SHMsg.screenForceResendAll]) }
    }

    private var lastSuppressionLog = Date.distantPast
    private var lastTileSummary = Date.distantPast
    private var tilesDroppedSinceSwitch = 0
    private var absoluteTilesSinceSwitch = 0
    private var localTilesSinceSwitch = 0
    private var lastTileLog = "none"

    private var releasingStartupModifiers = false

    private func allowsRemoteInput(_ kind: RemoteInputKind) -> Bool {
        let blocked = ViewOnlyPolicy.blocks(kind, viewOnly: isViewOnly)
        if blocked, releasingStartupModifiers {
            return false
        }
        if blocked, Date().timeIntervalSince(lastSuppressionLog) > 1 {
            lastSuppressionLog = Date()
            DiagnosticsLog.shared.log(
                "input",
                "View-only suppressed \(kind.rawValue)",
                severity: .warning,
                details: "monitor=\(monitorChoice.pillTitle)"
            )
        }
        return !blocked
    }

    func connect() {
        if connectInFlight, socket != nil, !connectionFailed {
            note("Connect already in progress target=\(launch.targetID)")
            return
        }
        let preservedFrame = framebufferImage
        let preservedDisplays = displays
        let preservedDisplayIndex = selectedDisplayIndex
        let preservedMonitor = monitorChoice
        disconnect()
        connectGeneration += 1
        connectInFlight = true
        if preservedFrame != nil, lastReadyAt != nil {
            framebufferImage = preservedFrame
            displays = preservedDisplays
            selectedDisplayIndex = preservedDisplayIndex
            monitorChoice = preservedMonitor
            isReconnecting = true
            status = "Reconnecting…"
        } else {
            isReconnecting = false
        }
        userEnded = false
        isTerminated = false
        connectionFailed = false
        isSessionReady = false
        setupComplete = false
        receivedMachineDetails = false
        waitingForRemoteAccept = false
        connectToSentAt = nil
        handshakeStartedAt = clock.now()
        serverLatencyMs = nil
        didSendInitialPing = false
        firstFrameRetriesUsed = 0
        tilesDrawnSinceConnect = 0
        pendingEarlyFrames.removeAll()
        earlyFramesDropped = 0
        binaryFramesReceived = 0
        lastConnectInboundAt = nil
        retryPending = false
        pausedConnectRemaining = nil
        pausedSetupRemaining = nil
        pausedFirstFrameRemaining = nil
        cancelFirstFrameWatchdog()
        linkCounters = SessionLinkCounters()
        pendingAutoQuality = nil
        pendingAutoQualityCount = 0
        lastAutoEvaluationAt = .distantPast
        didEvaluateInitialQuality = false
        connectProgressTask?.cancel()
        connectProgressTask = nil
        terminalStarted = false
        terminalBytesReceived = 0
        terminalShell = 0
        cadStatus = ""
        superKeyLatched = false
        layoutMode = .desktop
        showTerminal = false
        splitTerminal = false
        if !isReconnecting {
            monitorChoice = .display(0)
            selectedDisplayIndex = 0
        }
        viewportMemory.reset()
        performance = SessionPerformance()
        lastFramebufferPublish = .distantPast
        pendingFramebufferPublish = false
        conv = 0
        asyncConv = 0
        asyncHandlers.removeAll()
        pending.removeAll()
        let socket = WebTechSocket(
            url: settings.websocketURL,
            serverURL: settings.normalizedServerURL,
            host: settings.host,
            keychain: keychain,
            transportFactory: transportFactory
        )
        socket.delegate = self
        self.socket = socket
        if !isReconnecting {
            displays = []
            selectedDisplayIndex = 0
        }
        note("Opening session socket for \(launch.title) target=\(launch.targetID)")
        if !isReconnecting {
            status = "Connecting to \(launch.title)…"
        }
        let token = auth.currentSessionTokenWithSource()
        note("Session token source=\(token.source) length=\(token.token?.count ?? 0)")
        socket.connect(sessionToken: token.token, tokenSource: token.source)
        activeConnectTimeout = usesAdaptiveConnectTimeout
            ? SessionAutoPolicy.retryPlan(
                serverLatencyMs: nil,
                previousConnectMs: MachineConnectHistory.previousConnectMs(for: launch.targetID, keychain: keychain),
                attempt: automaticRetriesUsed
            ).connectTimeout
            : connectToTimeout
        startSetupWatchdog(
            generation: connectGeneration,
            timeout: activeConnectTimeout + setupTimeout
        )
        if connectPaused {
            connectPaused = false
            pauseConnectWork()
        }
    }

    func reconnectFromUser() {
        automaticRetriesUsed = 0
        retryTask?.cancel()
        retryTask = nil
        connect()
    }

    func disconnect() {
        let hadOpenSession = socket != nil || !pending.isEmpty || retryTask != nil || connectProgressTask != nil
        guard hadOpenSession else {
            DiagnosticsLog.shared.log("session", "Disconnect skipped; no open session target=\(launch.targetID)")
            return
        }
        DiagnosticsLog.shared.log("session", "Disconnecting session target=\(launch.targetID) userEnded=\(userEnded)")
        connectProgressTask?.cancel()
        connectProgressTask = nil
        cancelConnectTimeouts()
        cancelFirstFrameWatchdog()
        socket?.delegate = nil
        socket?.close()
        socket = nil
        let outstanding = pending
        pending.removeAll()
        outstanding.values.forEach { $0.resume(throwing: AuthError.transport("Session disconnected.")) }
    }

    func submitMachinePassword(_ password: String, remember: Bool) {
        needsMachinePassword = false
        startSetupWatchdog(generation: connectGeneration)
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
        selectMonitor(.display(index))
    }

    func selectMonitor(_ choice: MonitorChoice) {
        let resolved = DisplayGeometry.resolvedChoice(choice, displays: displays)
        monitorChoice = resolved
        if case .display(let index) = resolved {
            selectedDisplayIndex = index
        }
        if case .all = resolved {
            selectedDisplayIndex = DisplayGeometry.allMonitorsIndex
        }
        guard let display = selectedDisplay else { return }
        guard socket != nil, !connectionFailed else {
            connectionFailed = true
            status = "Disconnected. Tap Reconnect."
            DiagnosticsLog.shared.warning(
                "monitor",
                "Monitor switch ignored because the session socket is disconnected",
                details: "target=\(resolved.pillTitle)"
            )
            return
        }
        monitorSwitchGeneration += 1
        tilesDrawnSinceSwitch = 0
        tilesDroppedSinceSwitch = 0
        absoluteTilesSinceSwitch = 0
        localTilesSinceSwitch = 0
        lastTileSummary = .distantPast
        framebuffer.resize(width: display.logicalBounds.width, height: display.logicalBounds.height, clear: true)
        cursor = CGPoint(x: 40, y: 40)
        publishFramebuffer(force: true)
        let mode = resolved == .all ? "All Monitors" : "Single"
        DiagnosticsLog.shared.log(
            "monitor",
            "Switch requested \(resolved.pillTitle)",
            severity: .info,
            details: "mode=\(mode) grab=\(display.logicalBounds.x),\(display.logicalBounds.y) \(display.logicalBounds.width)x\(display.logicalBounds.height) scale=\(String(format: "%.2f", display.scaleFactor))"
        )
        note("Monitor \(resolved.pillTitle) grab=\(display.logicalBounds.width)x\(display.logicalBounds.height) origin=\(display.logicalBounds.x),\(display.logicalBounds.y)")
        let generation = monitorSwitchGeneration
        Task {
            await sendMonitorSwitch(generation: generation)
            try? await Task.sleep(for: .milliseconds(900))
            guard generation == monitorSwitchGeneration, tilesDrawnSinceSwitch == 0 else { return }
            DiagnosticsLog.shared.warning(
                "monitor",
                "Monitor switch drew no tiles; resending grab and full frame",
                details: "mode=\(monitorChoice == .all ? "All Monitors" : "Single") target=\(monitorChoice.pillTitle)"
            )
            note("Monitor switch drew no tiles; resending grab and full frame")
            await sendMonitorSwitch(generation: generation)
        }
    }

    private func resendScreenRequests() async {
        await requestGrab()
        try? await sendSession(subplane: 1, payload: ["type": SHMsg.screenContinuous, "continuousSend": true])
        try? await sendSession(subplane: 1, payload: ["type": SHMsg.screenForceResendAll])
    }

    private var activeFirstFrameWait: TimeInterval {
        if firstFrameTimeout != SessionConnectPolicy.firstFrameWait {
            return firstFrameTimeout
        }
        return SessionConnectPolicy.firstFrameWait(
            previousConnectMs: MachineConnectHistory.previousConnectMs(for: launch.targetID, keychain: keychain)
        )
    }

    private func sendMonitorSwitch(generation: Int, stopAfterFirstTile: Bool = false) async {
        guard let display = selectedDisplay else { return }
        DiagnosticsLog.shared.log(
            "screen",
            "Sending screen grab, continuous send, and full frame",
            severity: .info,
            details: "quality=\(effectiveQuality.title) comp=\(effectiveQuality.compression) depth=\(effectiveQuality.colorDepth) delay=\(effectiveQuality.suggestedDelay) grab=\(display.logicalBounds.width)x\(display.logicalBounds.height)"
        )
        for payload in DisplayGeometry.monitorSwitchPayloads(for: display, quality: effectiveQuality) {
            guard generation == monitorSwitchGeneration else { return }
            if stopAfterFirstTile, tilesDrawnSinceConnect > 0 { return }
            try? await sendSession(subplane: 1, payload: payload)
        }
    }

    func setQuality(_ next: SessionQuality) {
        quality = next
        next.save()
        if next == .auto {
            applyAutoQuality(
                SessionAutoPolicy.initialQuality(
                    serverLatencyMs: serverLatencyMs,
                    previousConnectMs: MachineConnectHistory.previousConnectMs(for: launch.targetID, keychain: keychain)
                ),
                reason: "manual Auto"
            )
        } else {
            effectiveQuality = next
            pendingAutoQuality = nil
            pendingAutoQualityCount = 0
        }
        note("Session quality \(next.title) effective=\(effectiveQuality.title) delay=\(effectiveQuality.suggestedDelay) comp=\(effectiveQuality.compression)")
        Task {
            await requestGrab()
            try? await sendSession(subplane: 1, payload: ["type": SHMsg.screenForceResendAll])
        }
    }

    func setAutomaticChecksPaused(_ paused: Bool) {
        automaticChecksPaused = paused
    }

    func holdConnectThroughBackground() {
        note("Holding pending connect while the app is in the background")
    }

    func pauseConnectAfterBackgroundHold() {
        pauseConnectWork()
    }

    func pauseConnectForBackground() {
        pauseConnectWork()
    }

    func resumeConnectAfterForeground(backgroundedFor: TimeInterval? = nil) {
        if connectPaused {
            resumeConnectWork()
        }
        let socketLost = socket == nil || connectionFailed || !isSessionReady
        let recent = (backgroundedFor ?? 0) <= 180
        if socketLost, !userEnded, lastReadyAt != nil, recent {
            note("Foreground resume is reconnecting the same machine and keeping the last frame")
            isReconnecting = true
            status = "Reconnecting…"
            connectionFailed = false
            connect()
        } else if connectionFailed, !userEnded, !isSessionReady {
            note("Foreground resume is reconnecting a session whose socket closed")
            connect()
        } else if !userEnded, !connectionFailed {
            note("Foreground resume kept the pending session socket")
        }
    }

    var qualityPillTitle: String {
        quality == .auto ? "Auto · \(effectiveQuality.shortTitle)" : quality.shortTitle
    }

    func sendMouseMove(x: Int, y: Int) {
        guard allowsRemoteInput(.mouseMove) else { return }
        guard let mapped = mappedMousePoint(x: x, y: y) else {
            if Date().timeIntervalSince(lastMoveLog) > 2 {
                lastMoveLog = Date()
                DiagnosticsLog.shared.log("mouse", "MOVE skipped; canvas bounds not ready")
            }
            return
        }
        cursor = CGPoint(x: mapped.localX, y: mapped.localY)
        live.noteInput()
        let payload = SessionMessages.mouseMove(x: mapped.remoteX, y: mapped.remoteY)
        if Date().timeIntervalSince(lastMoveLog) > 0.25 {
            lastMoveLog = Date()
            logMouse("MOVE", payload: payload, localX: mapped.localX, localY: mapped.localY)
        }
        enqueueMouse(payload)
    }

    func sendMouseButton(down: Bool, button: Int, native: Int, x: Int, y: Int) {
        guard allowsRemoteInput(down ? .mouseClick : .drag) else { return }
        guard let mapped = mappedMousePoint(x: x, y: y) else {
            DiagnosticsLog.shared.log("mouse", "\(down ? "DOWN" : "UP") skipped; canvas bounds not ready x=\(x) y=\(y)")
            return
        }
        cursor = CGPoint(x: mapped.localX, y: mapped.localY)
        live.noteInput()
        let payload = SessionMessages.mouseButton(down: down, button: button, native: native, x: mapped.remoteX, y: mapped.remoteY)
        logMouse(down ? "DOWN" : "UP", payload: payload, localX: mapped.localX, localY: mapped.localY)
        enqueueMouse(payload)
    }

    func sendWheel(_ amount: Int) {
        guard allowsRemoteInput(.scroll) else { return }
        guard amount != 0 else { return }
        DiagnosticsLog.shared.log("mouse", "WHEEL amount=\(amount)")
        live.noteInput()
        enqueueMouse(SessionMessages.mouseWheel(amount))
    }

    private func enqueueMouse(_ payload: [String: Any]) {
        if payload["type"] as? Int == SHMsg.mouseMove {
            pendingMouseMove = payload
            guard !mouseMoveFlushScheduled else { return }
            mouseMoveFlushScheduled = true
            mouseSender.enqueue { [weak self] in
                guard let self else { return }
                self.mouseMoveFlushScheduled = false
                guard let move = self.pendingMouseMove else { return }
                self.pendingMouseMove = nil
                try? await self.sendSession(subplane: 0, payload: move)
            }
            return
        }
        if let move = pendingMouseMove {
            pendingMouseMove = nil
            mouseSender.enqueue { [weak self] in
                try? await self?.sendSession(subplane: 0, payload: move)
            }
        }
        mouseSender.enqueue { [weak self] in
            try? await self?.sendSession(subplane: 0, payload: payload)
        }
    }

    func sendMappedKey(_ vk: Int, pressed: Bool, modifier: Int, andRelease: Bool = false) {
        guard allowsRemoteInput(.keyboard) else { return }
        live.noteInput()
        Task { try? await sendSession(subplane: 0, payload: JavaKeyMapper.mappedKeyMessage(javaKeycode: vk, pressed: pressed, modifier: modifier, andRelease: andRelease)) }
    }

    func sendChord(_ steps: [(vk: Int, pressed: Bool, modifier: Int, andRelease: Bool)]) {
        guard allowsRemoteInput(.shortcut) else { return }
        live.noteInput()
        Task {
            for step in steps {
                try? await sendSession(
                    subplane: 0,
                    payload: JavaKeyMapper.mappedKeyMessage(
                        javaKeycode: step.vk,
                        pressed: step.pressed,
                        modifier: step.modifier,
                        andRelease: step.andRelease
                    )
                )
            }
        }
    }

    func sendShortcut(_ item: ShortcutItem, modifiers: StickyModifiers) {
        guard allowsRemoteInput(.shortcut) else { return }
        switch item {
        case .escape:
            sendMappedKey(JavaKeyMapper.escape, pressed: true, modifier: modifiers.mask, andRelease: true)
        case .tab:
            sendMappedKey(JavaKeyMapper.tab, pressed: true, modifier: modifiers.mask, andRelease: true)
        case .altTab:
            sendChord([
                (JavaKeyMapper.alt, true, 0, false),
                (JavaKeyMapper.tab, true, SHModifier.alt, true),
                (JavaKeyMapper.alt, false, 0, false)
            ])
        case .taskManager:
            sendChord([
                (JavaKeyMapper.control, true, 0, false),
                (JavaKeyMapper.shift, true, SHModifier.ctrl, false),
                (JavaKeyMapper.escape, true, SHModifier.ctrl | SHModifier.shift, true),
                (JavaKeyMapper.shift, false, SHModifier.ctrl, false),
                (JavaKeyMapper.control, false, 0, false)
            ])
        case .winR:
            sendSuperChord(letter: "R")
        case .winX:
            sendSuperChord(letter: "X")
        case .copy:
            sendClipboardChord(letter: "C")
            fetchClipboard()
        case .paste:
            sendClipboard(paste: true)
        case .left:
            sendMappedKey(JavaKeyMapper.left, pressed: true, modifier: modifiers.mask, andRelease: true)
        case .up:
            sendMappedKey(JavaKeyMapper.up, pressed: true, modifier: modifiers.mask, andRelease: true)
        case .down:
            sendMappedKey(JavaKeyMapper.down, pressed: true, modifier: modifiers.mask, andRelease: true)
        case .right:
            sendMappedKey(JavaKeyMapper.right, pressed: true, modifier: modifiers.mask, andRelease: true)
        case .cad:
            sendCAD()
        default:
            if let vk = ShortcutItem.functionKey(item) {
                sendMappedKey(vk, pressed: true, modifier: modifiers.mask, andRelease: true)
            }
        }
    }

    private func sendSuperChord(letter: Character) {
        let vk = ShortcutChord.letterVK(letter)
        let superVK = osKind.superKeyCode
        let mask = osKind == .mac ? SHModifier.meta : SHModifier.meta
        sendChord([
            (superVK, true, 0, false),
            (vk, true, mask, true),
            (superVK, false, 0, false)
        ])
    }

    private func sendClipboardChord(letter: Character) {
        let vk = ShortcutChord.letterVK(letter)
        if osKind == .mac {
            sendChord([
                (JavaKeyMapper.meta, true, 0, false),
                (vk, true, SHModifier.meta, true),
                (JavaKeyMapper.meta, false, 0, false)
            ])
        } else {
            sendChord([
                (JavaKeyMapper.control, true, 0, false),
                (vk, true, SHModifier.ctrl, true),
                (JavaKeyMapper.control, false, 0, false)
            ])
        }
    }

    func sendUnicode(_ text: String, modifier: Int = 0) {
        guard allowsRemoteInput(.keyboard) else { return }
        live.noteInput()
        for scalar in text.unicodeScalars {
            let message = JavaKeyMapper.unicodeKeyMessage(codePoint: Int(scalar.value), pressed: true, modifier: modifier, andRelease: true)
            Task { try? await sendSession(subplane: 0, payload: message) }
        }
    }

    func typeText(_ text: String) {
        guard allowsRemoteInput(.typedText) else { return }
        let events = TypedInput.events(for: text)
        note("Enter as typed \(events.count) keys")
        Task {
            for event in events {
                try? await sendSession(subplane: 0, payload: TypedInput.keyMessage(for: event))
                try? await Task.sleep(nanoseconds: TypedInput.pacingNanoseconds)
            }
        }
    }

    func runToolboxItem(_ item: ToolboxItem) async {
        let command: [String: Any] = [
            "type": SHMsg.commandRunToolboxItem,
            "toolID": item.toolID,
            "id": item.toolID,
            "name": item.name,
            "toolboxItemID": item.toolID
        ]
        note("Running toolbox item \(item.name) id=\(item.toolID)")
        await sendAsync(command: [
            "type": SHMsg.requestElevationAndRun,
            "command": command
        ]) { [weak self] response in
            self?.handleElevationAndRun(response)
        }
        await sendAsync(command: command)
    }

    func rebootRemoteMachine() {
        rebootStatus = "Sending COMMAND_REBOOT…"
        Task {
            await sendAsync(command: RemoteRestart.command()) { [weak self] response in
                guard let self else { return }
                if ElevationAndRun.isError(response) || response["type"].int == SHMsg.error {
                    self.rebootStatus = "The server did not acknowledge COMMAND_REBOOT. Use the Terminal restart fallback."
                } else {
                    self.rebootStatus = "Restart requested"
                }
                self.note("REBOOT reply type=\(response["type"].int ?? 0)")
            }
            try? await Task.sleep(for: .seconds(2))
            if self.rebootStatus == "Sending COMMAND_REBOOT…" {
                self.rebootStatus = "No reboot acknowledgement from the WebTech bridge. Use the Terminal restart fallback."
            }
        }
    }

    func sendTerminalRestartFallback() {
        let command = RemoteRestart.terminalCommand(os: osKind)
        openTerminal()
        sendTerminal(command)
        rebootStatus = "Sent Terminal restart command"
        note("Terminal restart fallback os=\(osKind.rawValue)")
    }

    func browseRemotePath(_ path: String) {
        fileTransfer.phase = .listing
        fileTransfer.currentPath = path
        fileTransfer.status = "Listing \(path.isEmpty ? "volumes" : path)…"
        fileTransfer.lastError = ""
        Task {
            if path.isEmpty {
                try? await sendSession(subplane: FileTransferProtocol.subplane, payload: FileTransferProtocol.volumesRequest())
            } else {
                try? await sendSession(subplane: FileTransferProtocol.subplane, payload: FileTransferProtocol.intoDir(path))
            }
            try? await Task.sleep(for: .seconds(2.5))
            if fileTransfer.phase == .listing {
                fileTransfer.phase = .failed
                fileTransfer.lastError = FileTransferProtocol.limitation
                fileTransfer.status = "No file-transfer reply from the WebTech bridge."
            }
        }
    }

    func downloadRemoteFile(_ entry: RemoteFileEntry) {
        fileTransfer.phase = .downloading
        fileTransfer.progress = 0
        fileTransfer.bytesTransferred = 0
        fileTransfer.bytesExpected = entry.size ?? 0
        fileTransfer.downloadedFileURL = nil
        fileTransfer.status = "Downloading \(entry.name)…"
        downloadBuffer = Data()
        downloadName = entry.name
        Task {
            try? await sendSession(subplane: FileTransferProtocol.subplane, payload: FileTransferProtocol.requestFile(entry.path))
            try? await Task.sleep(for: .seconds(4))
            if fileTransfer.phase == .downloading {
                fileTransfer.phase = .failed
                fileTransfer.lastError = FileTransferProtocol.limitation
                fileTransfer.status = "Download did not start. The WebTech bridge may not expose FTP."
            }
        }
    }

    func uploadLocalFile(url: URL, remoteDirectory: String) {
        fileTransfer.phase = .uploading
        fileTransfer.progress = 0
        fileTransfer.status = "Uploading \(url.lastPathComponent)…"
        Task {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                fileTransfer.bytesExpected = Int64(data.count)
                let remotePath = FileTransferProtocol.join(remoteDirectory, url.lastPathComponent)
                try await sendSession(subplane: FileTransferProtocol.subplane, payload: FileTransferProtocol.fileName(remotePath, size: Int64(data.count)))
                let chunk = 24_000
                var offset = 0
                while offset < data.count {
                    let end = min(offset + chunk, data.count)
                    try await sendSession(subplane: FileTransferProtocol.subplane, payload: FileTransferProtocol.fileData(data.subdata(in: offset..<end)))
                    offset = end
                    fileTransfer.bytesTransferred = Int64(offset)
                    fileTransfer.progress = data.isEmpty ? 1 : Double(offset) / Double(data.count)
                }
                try await sendSession(subplane: FileTransferProtocol.subplane, payload: FileTransferProtocol.fileEnd())
                fileTransfer.phase = .finished
                fileTransfer.status = "Upload sent for \(url.lastPathComponent). If the remote folder does not change, the WebTech bridge likely ignored FTP."
            } catch {
                fileTransfer.phase = .failed
                fileTransfer.lastError = error.localizedDescription
                fileTransfer.status = "Upload failed"
            }
        }
    }

    func sendCAD() {
        guard allowsRemoteInput(.controlAltDelete) else { return }
        cadStatus = "Requesting Ctrl+Alt+Del…"
        Task {
            await sendAsync(
                command: [
                    "type": SHMsg.requestElevationAndRun,
                    "command": ["type": SHMsg.commandDoControlAltDelete]
                ]
            ) { [weak self] response in
                self?.handleElevationAndRun(response)
            }
            if let last = progressLog.last {
                note("CAD step 1 sent; waiting for elevation reply. last=\(last)")
            } else {
                note("CAD step 1 REQUEST_ELEVATION_AND_RUN sent")
            }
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
        layoutMode = .terminal
        showTerminal = true
        splitTerminal = false
        startTerminalIfNeeded()
        note("Layout terminal")
    }

    func openSplitTerminal() {
        layoutMode = .split
        showTerminal = true
        splitTerminal = true
        startTerminalIfNeeded()
        note("Layout split desktop+terminal")
    }

    func showDesktop() {
        layoutMode = .desktop
        showTerminal = false
        splitTerminal = false
        note("Layout desktop")
    }

    func restartTerminal() {
        terminalStarted = false
        terminalBytesReceived = 0
        terminal.reset()
        startTerminalIfNeeded()
        note("Restarting terminal shell")
    }

    func sendClipboard(paste: Bool) {
        if paste {
            guard allowsRemoteInput(.paste) else { return }
        }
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
        guard allowsRemoteInput(.terminal) else { return }
        startTerminalIfNeeded()
        guard setupComplete, terminalStarted else {
            note("TERMINAL_COMMAND skipped; waiting for SOCKET_PASSWORDOK")
            return
        }
        let payload = SessionMessages.terminalCommand(data)
        logTerminal("out", payload: payload)
        Task { try? await sendSession(subplane: 5, payload: payload) }
    }

    func resizeTerminal(rows: Int, cols: Int) {
        terminal.resize(rows: rows, cols: cols)
        guard setupComplete, terminalStarted else { return }
        let payload = SessionMessages.terminalWinSize(rows: terminal.rows, cols: terminal.cols)
        logTerminal("out", payload: payload)
        Task { try? await sendSession(subplane: 5, payload: payload) }
    }

    func startTerminalIfNeeded() {
        guard setupComplete else {
            note("TERMINAL_NEW deferred until SOCKET_PASSWORDOK")
            return
        }
        let shell = osKind.terminalShell
        terminalShell = shell
        if !terminalStarted {
            terminalStarted = true
            let payload = SessionMessages.terminalNew(shell: shell)
            logTerminal("out", payload: payload)
            Task { try? await sendSession(subplane: 5, payload: payload) }
        }
        resizeTerminal(rows: terminal.rows, cols: terminal.cols)
    }

    func endSession() {
        userEnded = true
        retryPending = false
        retryTask?.cancel()
        retryTask = nil
        automaticRetriesUsed = automaticRetryLimit
        Task {
            await sendAsync(command: ["type": SHMsg.commandTerminateSession])
            disconnect()
            isTerminated = true
        }
    }

    func closeByUser() {
        userEnded = true
        retryPending = false
        retryTask?.cancel()
        retryTask = nil
        automaticRetriesUsed = automaticRetryLimit
        disconnect()
        isTerminated = true
    }

    nonisolated func socketDidBecomeReady(_ socket: WebTechSocket, user: JSONValue) {
        Task { @MainActor in
            self.user = TechUser.parse(user)
            guard !self.connectionFailed, !self.userEnded else { return }
            self.note("Session metadata ready; sending connectTo for \(self.launch.targetID)")
            if !self.isReconnecting {
                self.status = "Connecting to \(self.launch.title)…"
            }
            await self.measureServerLatencyBeforeConnect()
            guard !self.userEnded, !self.connectionFailed else { return }
            await self.connectToTarget()
        }
    }

    nonisolated func socket(_ socket: WebTechSocket, didReceiveJSON value: JSONValue) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { self.handleJSON(value) }
        } else {
            Task { @MainActor in self.handleJSON(value) }
        }
    }

    nonisolated func socket(_ socket: WebTechSocket, didReceiveBinary data: Data) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { self.handleBinary(data) }
        } else {
            Task { @MainActor in self.handleBinary(data) }
        }
    }

    nonisolated func socket(_ socket: WebTechSocket, didChangeState state: WebTechSocketState, detail: String) {
        Task { @MainActor in
            self.note(detail)
            if (state == .closed || state == .failed) && !self.userEnded {
                self.connectionFailed = true
                self.status = "Disconnected. Tap Reconnect."
                DiagnosticsLog.shared.warning("session", "Session socket closed unexpectedly", details: detail)
                return
            }
            guard !self.connectionFailed else { return }
            self.status = detail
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
        connectToSentAt = clock.now()
        startConnectProgress()
        let generation = connectGeneration
        do {
            let response = try await transact(request, timeout: activeConnectTimeout)
            guard generation == connectGeneration, !connectionFailed else { return }
            let elapsed = connectToSentAt.map { SessionConnectPolicy.elapsedMilliseconds(since: $0) } ?? 0
            connectProgressTask?.cancel()
            connectProgressTask = nil
            note("connectTo response type=\(response["type"].int ?? 0) elapsedMs=\(elapsed)")
            if response["type"].int != SHPC.license {
                MachineConnectHistory.record(machineID: launch.targetID, connectMs: elapsed, keychain: keychain)
            }
            DiagnosticsLog.shared.flushPendingWrites()
            if response["type"].int == SHPC.license {
                failConnection(response["note"].string ?? "License limit reached", licenseOrPermissionFailure: true)
            } else {
                status = "Waiting for remote desktop…"
                startSetupWatchdog(generation: generation)
            }
        } catch {
            guard generation == connectGeneration, !userEnded, !connectionFailed else { return }
            let timedOut = (error as? AuthError)?.isTimeout == true
                || error.localizedDescription.localizedCaseInsensitiveContains("timed out")
            let elapsed = connectToSentAt.map { SessionConnectPolicy.elapsedMilliseconds(since: $0) } ?? 0
            failConnection(
                timedOut ? SessionConnectPolicy.timedOutStatus : error.localizedDescription,
                diagnostic: timedOut
                    ? "connectTo timed out after \(Int(activeConnectTimeout))s elapsedMs=\(elapsed)"
                    : "connectTo failed: \(error.localizedDescription)"
            )
        }
    }

    private func transact(_ request: [String: Any], timeout: TimeInterval) async throws -> JSONValue {
        guard let socket else { throw AuthError.transport("Session socket is not connected.") }
        let current = conv
        conv += 1
        return try await withCheckedThrowingContinuation { continuation in
            pending[current] = continuation
            startConnectTimeout(conv: current, timeout: timeout)
            Task {
                do {
                    try await socket.sendJSON(PlaneMultiplexer.wrapTransaction(conv: current, request: request))
                } catch {
                    self.connectToTimeoutTask?.cancel()
                    if let pendingContinuation = self.pending.removeValue(forKey: current) {
                        pendingContinuation.resume(throwing: error)
                    }
                }
            }
        }
    }

    private func handleJSON(_ value: JSONValue) {
        noteConnectInbound()
        if !isSessionReady {
            DiagnosticsLog.shared.log(
                "session",
                "Setup inbound",
                severity: .info,
                details: SessionConnectPolicy.setupSummary(value)
            )
            DiagnosticsLog.shared.flushPendingWrites()
        }
        guard let envelope = PlaneMultiplexer.parseEnvelope(value) else {
            if resumeTransactionIfPresent(value) { return }
            logUnhandled(value, reason: "missing plane")
            return
        }
        if envelope.plane == SHPlane.techServer {
            if resumeTransactionIfPresent(envelope.payload) || resumeTransactionIfPresent(value) {
                return
            }
            logUnhandled(value, reason: "unparsed plane 0")
            return
        }
        if envelope.plane == SHPlane.techNotify {
            handleNotify(envelope.payload)
            return
        }
        if envelope.plane == SHPlane.userConnect {
            handlePlane2(envelope.payload)
            return
        }
        logUnhandled(value, reason: "unknown plane")
    }

    @discardableResult
    private func resumeTransactionIfPresent(_ value: JSONValue) -> Bool {
        guard let transaction = PlaneMultiplexer.parsePlane0Response(value) else { return false }
        connectToTimeoutTask?.cancel()
        if let continuation = pending.removeValue(forKey: transaction.conv) {
            continuation.resume(returning: transaction.payload.object == nil ? value : transaction.payload)
            return true
        }
        DiagnosticsLog.shared.warning(
            "session",
            "Plane 0 response had no matching transaction",
            details: SessionConnectPolicy.setupSummary(value)
        )
        return true
    }

    private func handleNotify(_ payload: JSONValue) {
        let type = payload["type"].int ?? 0
        if type == SHPC.notifyBatch {
            let messages = SessionConnectPolicy.batchMessages(from: payload)
            if !isSessionReady {
                DiagnosticsLog.shared.log(
                    "session",
                    "Unpacking session notification batch",
                    severity: .info,
                    details: "count=\(messages.count) nestedTypes=\(SessionConnectPolicy.nestedNotificationTypes(payload).map(String.init).joined(separator: ","))"
                )
                DiagnosticsLog.shared.flushPendingWrites()
            }
            for message in messages {
                dispatchBatchedMessage(message)
            }
            return
        }
        switch type {
        case SHPC.notifyRemoteUserAccept:
            waitingForRemoteAccept = true
            status = "Waiting for the remote user to accept"
            note("Remote user accept required")
            extendConnectTimeout(SessionConnectPolicy.remoteAcceptTimeout)
            startSetupWatchdog(generation: connectGeneration, timeout: SessionConnectPolicy.remoteAcceptTimeout)
        case SHPC.notifySGUpdating:
            status = "Remote machine is updating"
            note("Remote machine is updating")
            startSetupWatchdog(generation: connectGeneration)
        default:
            if type == SHPC.notifyTechOnline || type == SHPC.notifyTechOffline {
                DiagnosticsLog.shared.log(
                    "session",
                    type == SHPC.notifyTechOnline ? "Technician online" : "Technician offline",
                    severity: .info,
                    details: "type=\(type)"
                )
            } else if SessionConnectPolicy.isIgnoredConsoleNotification(type) {
                if !isSessionReady {
                    DiagnosticsLog.shared.log(
                        "session",
                        "Ignored console notification",
                        severity: .info,
                        details: "type=\(type)"
                    )
                }
            } else {
                DiagnosticsLog.shared.log(
                    "session",
                    "Unhandled session notification",
                    severity: .warning,
                    details: "type=\(type)"
                )
            }
        }
    }

    private func dispatchBatchedMessage(_ message: JSONValue) {
        if message["plane"].int != nil {
            handleJSON(message)
            return
        }
        if resumeTransactionIfPresent(message) {
            return
        }
        if message["payload"]["conv"].int != nil, resumeTransactionIfPresent(message["payload"]) {
            return
        }
        handleNotify(message)
    }

    private func extendConnectTimeout(_ timeout: TimeInterval) {
        guard let current = pending.keys.sorted().first else { return }
        startConnectTimeout(conv: current, timeout: timeout)
    }

    private func startConnectTimeout(conv current: Int, timeout: TimeInterval) {
        connectToTimeoutTask?.cancel()
        connectTimeoutStartedAt = clock.now()
        connectTimeoutDuration = timeout
        connectToTimeoutTask = Task { [weak self] in
            guard let self else { return }
            await self.clock.sleep(seconds: max(timeout, 0.05))
            guard !Task.isCancelled else { return }
            self.handleConnectTimeout(conv: current, timeout: timeout)
        }
    }

    private func handleConnectTimeout(conv current: Int, timeout: TimeInterval) {
        guard pending[current] != nil else { return }
        let elapsed = connectToSentAt.map { clock.now().timeIntervalSince($0) } ?? timeout
        let inboundAge = lastConnectInboundAt.map { clock.now().timeIntervalSince($0) }
        if !waitingForRemoteAccept,
           SessionConnectPolicy.shouldExtendConnectWait(
            socketAlive: socket != nil,
            secondsSinceLastInbound: inboundAge,
            elapsed: elapsed,
            ceiling: connectWaitCeiling
           ) {
            let extra = SessionConnectPolicy.extendedConnectWait(elapsed: elapsed, ceiling: connectWaitCeiling)
            status = SessionConnectPolicy.stillWaitingForMachineStatus
            note("Connect wait extended elapsedMs=\(Int(elapsed * 1000)) extraMs=\(Int(extra * 1000))")
            DiagnosticsLog.shared.log(
                "session",
                "Extended connect wait because the socket is still receiving",
                severity: .info,
                details: "conv=\(current) elapsedMs=\(Int(elapsed * 1000)) extraMs=\(Int(extra * 1000))"
            )
            startConnectTimeout(conv: current, timeout: extra)
            return
        }
        if let pendingContinuation = pending.removeValue(forKey: current) {
            DiagnosticsLog.shared.warning(
                "session",
                "Timed out waiting for transaction response",
                details: "conv=\(current) timeout=\(timeout)s elapsedMs=\(Int(elapsed * 1000)) waitingForRemoteAccept=\(waitingForRemoteAccept)"
            )
            pendingContinuation.resume(throwing: AuthError.transport("Connection timed out."))
        }
    }

    private func noteConnectInbound() {
        guard connectToSentAt != nil, !isSessionReady else { return }
        lastConnectInboundAt = clock.now()
    }

    private func startSetupWatchdog(generation: Int, timeout: TimeInterval? = nil) {
        setupTimeoutTask?.cancel()
        let limit = timeout ?? setupTimeout
        setupWatchdogStartedAt = clock.now()
        setupWatchdogDuration = limit
        setupTimeoutTask = Task { [weak self] in
            guard let self else { return }
            await self.clock.sleep(seconds: max(limit, 0.05))
            guard !Task.isCancelled else { return }
            guard generation == self.connectGeneration else { return }
            guard !self.setupComplete, !self.connectionFailed, !self.userEnded else { return }
            if self.needsMachinePassword { return }
            self.failConnection(
                SessionConnectPolicy.setupTimedOutStatus,
                diagnostic: "Session setup timed out after \(Int(limit))s ready=\(self.isSessionReady) details=\(self.receivedMachineDetails)"
            )
        }
    }

    private func cancelConnectTimeouts() {
        connectToTimeoutTask?.cancel()
        connectToTimeoutTask = nil
        setupTimeoutTask?.cancel()
        setupTimeoutTask = nil
        connectTimeoutStartedAt = nil
        setupWatchdogStartedAt = nil
    }

    private func abandonPendingConnectTransactions() {
        let outstanding = pending
        pending.removeAll()
        outstanding.values.forEach { $0.resume(returning: .object(["type": .number(1)])) }
    }

    private func failConnection(_ message: String, diagnostic: String? = nil, licenseOrPermissionFailure: Bool = false) {
        guard !userEnded else { return }
        let canRetry = SessionAutoPolicy.shouldAutoRetry(
            automaticRetriesUsed: automaticRetriesUsed,
            limit: automaticRetryLimit,
            userEnded: userEnded,
            waitingForRemoteAccept: waitingForRemoteAccept,
            licenseOrPermissionFailure: licenseOrPermissionFailure
        )
        connectionFailed = true
        connectInFlight = false
        isSessionReady = false
        status = message
        note(diagnostic ?? message)
        DiagnosticsLog.shared.warning("session", diagnostic ?? message)
        DiagnosticsLog.shared.flushPendingWrites()
        disconnect()
        if canRetry {
            automaticRetriesUsed += 1
            connectionFailed = false
            let delay = SessionAutoPolicy.retryPlan(
                serverLatencyMs: serverLatencyMs,
                previousConnectMs: MachineConnectHistory.previousConnectMs(for: launch.targetID, keychain: keychain),
                attempt: automaticRetriesUsed
            ).reconnectDelay
            status = "Retrying connection…"
            note("Automatic retry \(automaticRetriesUsed) of \(automaticRetryLimit) delayMs=\(Int(delay * 1000))")
            scheduleRetry(after: delay)
            return
        }
        connectionFailed = true
        status = message
    }

    private func logUnhandled(_ value: JSONValue, reason: String) {
        DiagnosticsLog.shared.warning(
            "session",
            "Unhandled incoming session message (\(reason))",
            details: SessionConnectPolicy.unhandledSummary(value)
        )
    }

    private func handlePlane2(_ payload: JSONValue) {
        if !receivedMachineDetails {
            receivedMachineDetails = true
            note("Machine details received")
            status = "Negotiating remote session…"
            return
        }
        guard let nested = PlaneMultiplexer.parseNestedSession(payload) else {
            logUnhandled(payload, reason: "unparsed session payload")
            return
        }
        switch nested.plane {
        case 0: handleSetupOrInput(nested.payload)
        case 1: handleScreen(nested.payload)
        case 2: handleClipboard(nested.payload)
        case 4: handleAsync(nested.payload)
        case 5: handleTerminal(nested.payload)
        case FileTransferProtocol.subplane: handleFileTransfer(nested.payload)
        default:
            DiagnosticsLog.shared.warning(
                "session",
                "Unhandled session subplane",
                details: "plane=\(nested.plane) type=\(nested.payload["type"].int ?? 0)"
            )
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
            setupTimeoutTask?.cancel()
        case SHMsg.socketPasswordOK:
            note("SOCKET_PASSWORDOK")
            Task { await finishSetup() }
        default:
            DiagnosticsLog.shared.warning(
                "session",
                "Unhandled setup message",
                details: "type=\(type)"
            )
        }
    }

    private func finishSetup() async {
        guard let user else { return }
        try? await sendSession(subplane: 0, payload: user.basicTechUser)
        setupComplete = true
        isSessionReady = true
        connectInFlight = false
        isReconnecting = false
        lastReadyAt = clock.now()
        waitingForRemoteAccept = false
        abandonPendingConnectTransactions()
        cancelConnectTimeouts()
        status = tilesDrawnSinceConnect > 0 ? "Connected" : SessionConnectPolicy.waitingForScreenStatus
        note("Session setup complete after SOCKET_PASSWORDOK; requesting screen")
        DiagnosticsLog.shared.log(
            "screen",
            "Sending continuous screen send",
            severity: .info,
            details: "quality=\(effectiveQuality.title) comp=\(effectiveQuality.compression)"
        )
        try? await sendSession(subplane: 1, payload: ["type": SHMsg.screenContinuous, "continuousSend": true])
        if selectedDisplay != nil, tilesDrawnSinceConnect == 0 {
            startFirstFrameWatchdog()
        }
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
            note(DisplayGeometry.diagnosticNote(for: payload, displays: displays))
            monitorChoice = DisplayGeometry.retainedChoice(monitorChoice, displays: displays)
            if case .display(let index) = monitorChoice {
                selectedDisplayIndex = index
            } else if case .all = monitorChoice {
                selectedDisplayIndex = DisplayGeometry.allMonitorsIndex
            }
            if selectedDisplay != nil {
                let display = selectedDisplay!
                framebuffer.resize(width: display.logicalBounds.width, height: display.logicalBounds.height)
                publishFramebuffer(force: true)
                let generation = monitorSwitchGeneration
                Task { await sendMonitorSwitch(generation: generation, stopAfterFirstTile: true) }
                replayEarlyFrames()
                if setupComplete, tilesDrawnSinceConnect == 0 {
                    startFirstFrameWatchdog()
                }
            }
        case SHMsg.screenPacketAsPNG:
            drawJSONTile(payload)
            publishFramebuffer()
        case SHMsg.screenPacketBatch:
            for message in payload["messages"].array ?? [] {
                drawJSONTile(message)
            }
            publishFramebuffer()
        default:
            break
        }
    }

    private func handleBinary(_ data: Data) {
        noteConnectInbound()
        binaryFramesReceived += 1
        if binaryFramesReceived == 1 || binaryFramesReceived % 25 == 0 {
            DiagnosticsLog.shared.log(
                "screen",
                "Binary frame received",
                severity: .info,
                details: "count=\(binaryFramesReceived) bytes=\(data.count) displayReady=\(selectedDisplay != nil)"
            )
        }
        let started = Date()
        let gapMs = lastFrameArrival == .distantPast ? 0 : Int(started.timeIntervalSince(lastFrameArrival) * 1000)
        lastFrameArrival = started
        guard selectedDisplay != nil else {
            bufferEarlyFrame(.binary(data))
            return
        }
        drawBinaryFrame(data, started: started, gapMs: gapMs)
    }

    private func drawBinaryFrame(_ data: Data, started: Date, gapMs: Int) {
        do {
            let frame = try SHWBDecoder.decode(data)
            if shouldCollectLinkSamples {
                linkCounters.notePacket(bytes: data.count)
            }
            guard let display = selectedDisplay else {
                bufferEarlyFrame(.binary(data))
                return
            }
            for tile in frame.tiles {
                let scale = DisplayGeometry.scaleFactor(forTileX: tile.x, y: tile.y, displays: displays, fallback: display)
                let drawn = framebuffer.draw(tile: tile, display: display, scaleFactor: scale)
                noteTile(x: tile.x, y: tile.y, drawn: drawn, display: display, source: "shwb")
                if drawn {
                    DiagnosticsLog.shared.noteTileDrawn()
                    tilesDrawnSinceSwitch += 1
                    tilesSincePerfLog += 1
                    noteFirstTileDrawn()
                }
            }
            let drawMs = Date().timeIntervalSince(started) * 1000
            drawMillisecondsSincePerfLog += drawMs
            if shouldCollectLinkSamples {
                if pendingFramebufferPublish {
                    linkCounters.noteBacklog()
                }
                linkCounters.noteFrame(drawMs: drawMs, inputResponseMs: live.performance.latencyMs > 0 ? live.performance.latencyMs : nil)
            }
            publishFramebuffer()
            notePerformance(frameGapMs: gapMs)
            evaluateAutoQualityIfNeeded()
        } catch {
            DiagnosticsLog.shared.error("shwb", "Tile decode failed: \(error)")
        }
    }

    private func drawJSONTile(_ payload: JSONValue) {
        guard let display = selectedDisplay else {
            bufferEarlyFrame(.jsonTile(payload))
            return
        }
        let x = payload["x"].int ?? 0
        let y = payload["y"].int ?? 0
        var png = Data()
        if let img = payload["img"].string, let decoded = Data(base64Encoded: img) {
            png = decoded
        } else if let encoded = payload["pngBytes"].string, let decoded = Data(base64Encoded: encoded) {
            png = decoded
        }
        guard !png.isEmpty else {
            DiagnosticsLog.shared.warning("tile", "JSON tile decode failed", details: "x=\(x) y=\(y)")
            return
        }
        let scale = DisplayGeometry.scaleFactor(forTileX: x, y: y, displays: displays, fallback: display)
        let drawn = framebuffer.draw(tile: ScreenTile(type: SHMsg.screenPacketAsPNG, x: x, y: y, pngData: png), display: display, scaleFactor: scale)
        noteTile(x: x, y: y, drawn: drawn, display: display, source: "json")
        if drawn {
            DiagnosticsLog.shared.noteTileDrawn()
            tilesDrawnSinceSwitch += 1
            noteFirstTileDrawn()
        }
    }

    private func handleClipboard(_ payload: JSONValue) {
        if payload["type"].int == SHMsg.clipGetState, let text = payload["textContent"].string {
            clipboardText = text
            UIPasteboard.general.string = text
        }
    }

    private func handleAsync(_ payload: JSONValue) {
        let type = payload["type"].int ?? 0
        if type != -1061158856 && type != -1061158855 {
            DiagnosticsLog.shared.log(
                "session",
                "ASYNC inbound type=\(type) conv=\(payload["conv"].string ?? "") commandType=\(payload["command"]["type"].int ?? 0)"
            )
        }
        if payload["type"].int == SHMsg.commandSessionInfo || payload["machineTitle"].string != nil {
            machineTitle = payload["machineTitle"].string ?? machineTitle
            hostname = payload["hostname"].string ?? hostname
            osName = payload["osNameWithBitness"].string ?? osName
            note("SESSION_INFO os=\(osName)")
        }
        if payload["type"].int == SHMsg.waylandCaptureWarning {
            status = "Wayland capture warning"
        }
        if let conv = payload["conv"].string {
            let command = payload["command"]
            if let handler = asyncHandlers.removeValue(forKey: conv) {
                handler(command.object == nil ? payload : command)
            }
        }
    }

    private func handleElevationAndRun(_ response: JSONValue) {
        note("CAD elevation reply type=\(response["type"].int ?? 0)")
        if let command = ElevationAndRun.followUpCommand(from: response) {
            cadStatus = "Sending Ctrl+Alt+Del"
            Task {
                await sendAsync(command: command)
                cadStatus = "Ctrl+Alt+Del sent"
                note("CAD step 2 command type=\(command["type"] as? Int ?? 0)")
            }
        } else if ElevationAndRun.isElevationRequired(response) {
            cadStatus = "Elevation required"
            status = "Elevation required for Ctrl+Alt+Del"
            note("CAD ERROR_ELEVATION_REQUIRED")
        } else if ElevationAndRun.isError(response) {
            cadStatus = "Ctrl+Alt+Del failed"
            note("CAD ERROR type=\(response["type"].int ?? 0)")
        } else {
            cadStatus = "Ctrl+Alt+Del reply \(response["type"].int ?? 0)"
            note("CAD unexpected reply type=\(response["type"].int ?? 0)")
        }
    }

    private var asyncHandlers: [String: (JSONValue) -> Void] = [:]

    private func handleFileTransfer(_ payload: JSONValue) {
        let type = payload["type"].int ?? 0
        switch type {
        case SHMsg.ftpDir, SHMsg.ftpVolumes:
            fileTransfer.entries = FileTransferProtocol.parseEntries(payload, currentPath: fileTransfer.currentPath)
            fileTransfer.phase = .idle
            fileTransfer.status = fileTransfer.entries.isEmpty ? "Empty folder" : "\(fileTransfer.entries.count) items"
        case SHMsg.ftpFilename:
            downloadName = payload["filename"].string ?? payload["name"].string ?? downloadName
            fileTransfer.bytesExpected = Int64(payload["size"].int ?? payload["length"].int ?? 0)
            downloadBuffer = Data()
            fileTransfer.phase = .downloading
        case SHMsg.ftpFileData:
            if let chunk = FileTransferProtocol.decodeFileChunk(payload) {
                downloadBuffer.append(chunk)
                fileTransfer.bytesTransferred = Int64(downloadBuffer.count)
                if fileTransfer.bytesExpected > 0 {
                    fileTransfer.progress = min(Double(downloadBuffer.count) / Double(fileTransfer.bytesExpected), 1)
                }
            }
        case SHMsg.ftpFileEnd:
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(downloadName)
            try? downloadBuffer.write(to: url)
            fileTransfer.downloadedFileURL = url
            fileTransfer.phase = .finished
            fileTransfer.progress = 1
            fileTransfer.status = "Downloaded \(downloadName)"
        case SHMsg.ftpError:
            fileTransfer.phase = .failed
            fileTransfer.lastError = payload["error"].string ?? payload["message"].string ?? "Remote file transfer error"
            fileTransfer.status = fileTransfer.lastError
        default:
            break
        }
    }

    private func handleTerminal(_ payload: JSONValue) {
        logTerminal("in", json: payload)
        if payload["type"].int == SHMsg.terminalOutput {
            let data = terminalOutputString(payload)
            if !data.isEmpty {
                terminalBytesReceived += data.utf8.count
                terminal.feed(data)
            }
        }
    }

    private func terminalOutputString(_ payload: JSONValue) -> String {
        if let text = payload["data"].string, !text.isEmpty { return text }
        if let text = payload["dataString"].string, !text.isEmpty { return text }
        if let bytes = payload["data"].array {
            let values = bytes.compactMap(\.int).map { UInt8(truncatingIfNeeded: $0) }
            return String(decoding: values, as: UTF8.self)
        }
        return ""
    }

    private func requestGrab() async {
        guard let display = selectedDisplay else { return }
        try? await sendSession(subplane: 1, payload: DisplayGeometry.grabPayload(for: display, quality: effectiveQuality))
    }

    private func sendAsync(command: [String: Any], handler: ((JSONValue) -> Void)? = nil) async {
        let conv = String(asyncConv)
        asyncConv += 1
        if let handler { asyncHandlers[conv] = handler }
        let payload = SessionMessages.asyncCommand(conv: conv, command: command)
        if let text = try? JSONDict.string(PlaneMultiplexer.wrapSession(subplane: 4, payload: payload)) {
            note("ASYNC outbound \(text)")
        }
        try? await sendSession(subplane: 4, payload: payload)
    }

    private func sendSession(subplane: Int, payload: [String: Any]) async throws {
        try await socket?.sendJSON(PlaneMultiplexer.wrapSession(subplane: subplane, payload: payload))
    }

    private func releaseModifiers() {
        releasingStartupModifiers = true
        defer { releasingStartupModifiers = false }
        if isViewOnly {
            DiagnosticsLog.shared.log(
                "input",
                "Skipped startup modifier release while View-Only is on",
                severity: .info,
                details: "monitor=\(monitorChoice.pillTitle)"
            )
            return
        }
        for vk in [JavaKeyMapper.shift, JavaKeyMapper.control, JavaKeyMapper.alt, JavaKeyMapper.meta, JavaKeyMapper.windows] {
            sendMappedKey(vk, pressed: false, modifier: 0)
        }
    }

    private func mappedMousePoint(x: Int, y: Int) -> (localX: Int, localY: Int, remoteX: Int, remoteY: Int)? {
        let width = selectedDisplay?.logicalBounds.width ?? framebuffer.width
        let height = selectedDisplay?.logicalBounds.height ?? framebuffer.height
        guard width > 1, height > 1 else { return nil }
        let local = MouseMapping.clampLocal(x: x, y: y, width: width, height: height)
        let originX = selectedDisplay?.logicalBounds.x ?? 0
        let originY = selectedDisplay?.logicalBounds.y ?? 0
        let remote = MouseMapping.absolute(localX: local.x, localY: local.y, originX: originX, originY: originY)
        if local.x != x || local.y != y {
            DiagnosticsLog.shared.warning(
                "mouse",
                "Clamped pointer \(x),\(y) to \(local.x),\(local.y)",
                details: "monitor=\(monitorChoice.pillTitle) canvas=\(width)x\(height) origin=\(originX),\(originY)"
            )
        }
        return (local.x, local.y, remote.x, remote.y)
    }

    private func logMouse(_ kind: String, payload: [String: Any], localX: Int, localY: Int) {
        let originX = selectedDisplay?.logicalBounds.x ?? 0
        let originY = selectedDisplay?.logicalBounds.y ?? 0
        let point = payload["point"] as? [String: Int]
        let remoteX = point?["x"] ?? localX + originX
        let remoteY = point?["y"] ?? localY + originY
        DiagnosticsLog.shared.log(
            "mouse",
            "\(kind) canvas=\(localX),\(localY) remote=\(remoteX),\(remoteY)",
            severity: .debug,
            details: "monitor=\(monitorChoice.pillTitle) mode=\(monitorChoice == .all ? "All Monitors" : "Single") origin=\(originX),\(originY) viewOnly=\(isViewOnly)"
        )
    }

    private func noteTile(x: Int, y: Int, drawn: Bool, display: RemoteDisplay, source: String) {
        let placement = DisplayGeometry.canvasPlacement(tileX: x, tileY: y, tileWidth: 1, tileHeight: 1, display: display)
        if let placement {
            if placement.space == .absolute {
                absoluteTilesSinceSwitch += 1
            } else {
                localTilesSinceSwitch += 1
            }
            lastTileLog = "\(source) tile=\(x),\(y) canvas=\(placement.x),\(placement.y) space=\(placement.space.rawValue)"
        } else {
            lastTileLog = "\(source) tile=\(x),\(y) dropped"
        }
        if !drawn {
            tilesDroppedSinceSwitch += 1
            if tilesDroppedSinceSwitch <= 5 || tilesDroppedSinceSwitch % 50 == 0 {
                DiagnosticsLog.shared.warning(
                    "tile",
                    "Dropped tile \(x),\(y)",
                    details: "source=\(source) monitor=\(monitorChoice.pillTitle) bounds=\(display.logicalBounds.x),\(display.logicalBounds.y) \(display.logicalBounds.width)x\(display.logicalBounds.height) dropped=\(tilesDroppedSinceSwitch)"
                )
            }
            return
        }
        if tilesDrawnSinceSwitch < 3 {
            DiagnosticsLog.shared.log(
                "tile",
                "First tile after switch",
                severity: .info,
                details: lastTileLog + " monitor=\(monitorChoice.pillTitle)"
            )
        }
        if Date().timeIntervalSince(lastTileSummary) >= 2 {
            lastTileSummary = Date()
            DiagnosticsLog.shared.log(
                "tile",
                "Canvas summary",
                severity: .debug,
                details: "drawn=\(tilesDrawnSinceSwitch) dropped=\(tilesDroppedSinceSwitch) absolute=\(absoluteTilesSinceSwitch) local=\(localTilesSinceSwitch) last=\(lastTileLog) canvas=\(framebuffer.width)x\(framebuffer.height)"
            )
        }
    }

    private func logTerminal(_ direction: String, payload: [String: Any]) {
        let wrapped = PlaneMultiplexer.wrapSession(subplane: 5, payload: payload)
        let json = (try? JSONDict.string(wrapped)) ?? "\(payload)"
        note("TERMINAL \(direction) \(json)")
    }

    private func logTerminal(_ direction: String, json payload: JSONValue) {
        note("TERMINAL \(direction) type=\(payload["type"].int ?? 0) bytes=\((payload["data"].string ?? payload["dataString"].string ?? "").utf8.count)")
    }

    private func publishFramebuffer(force: Bool = false) {
        let interval = max(effectiveQuality.clientPublishInterval, 1.0 / 60.0)
        if !force, Date().timeIntervalSince(lastFramebufferPublish) < interval {
            if !pendingFramebufferPublish {
                pendingFramebufferPublish = true
                let delay = interval
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(delay))
                    if self.pendingFramebufferPublish {
                        self.publishFramebuffer(force: true)
                    }
                }
            }
            return
        }
        pendingFramebufferPublish = false
        lastFramebufferPublish = Date()
        let started = Date()
        live.noteFrame()
        if let image = framebuffer.snapshot() {
            framebufferImage = UIImage(cgImage: image)
        }
        publishMillisecondsSincePerfLog += Date().timeIntervalSince(started) * 1000
    }

    private func notePerformance(frameGapMs: Int) {
        guard Date().timeIntervalSince(lastPerfLog) >= 2 else { return }
        lastPerfLog = Date()
        DiagnosticsLog.shared.log(
            "perf",
            "Session timing",
            severity: .info,
            details: "tiles=\(tilesSincePerfLog) drawMs=\(Int(drawMillisecondsSincePerfLog.rounded())) publishMs=\(Int(publishMillisecondsSincePerfLog.rounded())) frameGapMs=\(frameGapMs) canvas=\(framebuffer.width)x\(framebuffer.height)"
        )
        tilesSincePerfLog = 0
        drawMillisecondsSincePerfLog = 0
        publishMillisecondsSincePerfLog = 0
    }

    private func refreshConnectTimeout() {
        if usesAdaptiveConnectTimeout {
            let plan = SessionAutoPolicy.retryPlan(
                serverLatencyMs: serverLatencyMs,
                previousConnectMs: MachineConnectHistory.previousConnectMs(for: launch.targetID, keychain: keychain),
                attempt: automaticRetriesUsed
            )
            activeConnectTimeout = plan.connectTimeout
        } else {
            activeConnectTimeout = connectToTimeout
        }
    }

    private func measureServerLatencyBeforeConnect() async {
        guard !didSendInitialPing else { return }
        didSendInitialPing = true
        let generation = connectGeneration
        let pingSeconds = await pingWithTimeout(SessionAutoPolicy.pingTimeout)
        guard generation == connectGeneration, !userEnded else { return }
        if let pingSeconds {
            serverLatencyMs = max(1, Int((pingSeconds * 1000).rounded()))
            note("Server ping elapsedMs=\(serverLatencyMs ?? 0)")
        } else {
            serverLatencyMs = nil
            note("Server ping unavailable; using neutral latency fallback")
        }
        refreshConnectTimeout()
        if quality == .auto {
            applyAutoQuality(
                SessionAutoPolicy.initialQuality(
                    serverLatencyMs: serverLatencyMs,
                    previousConnectMs: MachineConnectHistory.previousConnectMs(for: launch.targetID, keychain: keychain)
                ),
                reason: serverLatencyMs == nil ? "neutral fallback" : "initial ping"
            )
        }
        note("Connect timeout \(Int(activeConnectTimeout))s attempt=\(automaticRetriesUsed)")
    }

    private func pingWithTimeout(_ timeout: TimeInterval) async -> TimeInterval? {
        await withTaskGroup(of: TimeInterval?.self) { group in
            group.addTask { [socket] in
                await socket?.ping()
            }
            group.addTask { [clock] in
                await clock.sleep(seconds: timeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    private func applyAutoQuality(_ next: SessionQuality, reason: String) {
        guard quality == .auto else { return }
        let resolved = next.grabQuality
        guard resolved != effectiveQuality else { return }
        effectiveQuality = resolved
        lastAutoSwitchAt = Date()
        note("Auto quality \(resolved.title) reason=\(reason)")
    }

    private var shouldCollectLinkSamples: Bool {
        SessionAutoPolicy.shouldCollectLinkSamples(
            autoMode: quality == .auto,
            paused: SessionAutoPolicy.shouldPauseAutomaticChecks(
                backgrounded: automaticChecksPaused,
                disconnected: connectionFailed || userEnded
            ),
            sessionReady: isSessionReady
        )
    }

    private func evaluateAutoQualityIfNeeded() {
        guard shouldCollectLinkSamples else { return }
        let constrained = ProcessInfo.processInfo.isLowPowerModeEnabled
            || ProcessInfo.processInfo.thermalState == .serious
            || ProcessInfo.processInfo.thermalState == .critical
        let now = Date()
        let interval = SessionAutoPolicy.evaluationInterval(
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermalSeriousOrWorse: ProcessInfo.processInfo.thermalState == .serious
                || ProcessInfo.processInfo.thermalState == .critical,
            initialSample: !didEvaluateInitialQuality
        )
        guard now.timeIntervalSince(lastAutoEvaluationAt) >= interval else { return }
        lastAutoEvaluationAt = now
        didEvaluateInitialQuality = true
        linkCounters.evaluations += 1
        let recommended = SessionAutoPolicy.recommendedQuality(
            current: effectiveQuality,
            drawMs: linkCounters.averageDrawMs(),
            inputResponseMs: linkCounters.inputResponseMs > 0 ? linkCounters.inputResponseMs : nil,
            backlog: linkCounters.hasBacklog,
            conservePower: constrained
        )
        let decision = SessionAutoPolicy.nextQuality(
            current: effectiveQuality,
            recommended: recommended,
            pending: pendingAutoQuality,
            pendingCount: pendingAutoQualityCount,
            secondsSinceLastSwitch: now.timeIntervalSince(lastAutoSwitchAt)
        )
        pendingAutoQuality = decision.pending
        pendingAutoQualityCount = decision.pendingCount
        linkCounters.resetWindow()
        guard decision.switched else { return }
        applyAutoQuality(decision.quality, reason: constrained ? "power constraint" : "session sample")
        Task {
            await requestGrab()
            try? await sendSession(subplane: 1, payload: ["type": SHMsg.screenForceResendAll])
        }
    }

    private func note(_ message: String) {
        progressLog.append(message)
        if progressLog.count > 40 {
            progressLog.removeFirst(progressLog.count - 40)
        }
        DiagnosticsLog.shared.log("session", message)
    }

    private func startConnectProgress() {
        connectProgressTask?.cancel()
        let generation = connectGeneration
        let started = clock.now()
        connectProgressTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                guard generation == self.connectGeneration, !self.userEnded, !self.connectionFailed else { return }
                guard self.connectToSentAt != nil, !self.isSessionReady else { return }
                let elapsed = max(0, Int(self.clock.now().timeIntervalSince(started).rounded()))
                self.status = SessionConnectPolicy.waitingForMachineStatus(title: self.launch.title, elapsedSeconds: elapsed)
                await self.clock.sleep(seconds: 1)
            }
        }
    }

    private func scheduleRetry(after delay: TimeInterval) {
        let generation = connectGeneration
        retryTask?.cancel()
        retryPending = true
        guard !connectPaused else {
            note("Automatic retry paused while the app is in the background")
            return
        }
        retryTask = Task { [weak self] in
            guard let self else { return }
            await self.clock.sleep(seconds: delay)
            guard !Task.isCancelled, generation == self.connectGeneration, !self.userEnded, !self.connectPaused else { return }
            self.retryPending = false
            self.retryTask = nil
            self.connect()
        }
    }

    private func pauseConnectWork() {
        guard !connectPaused else { return }
        connectPaused = true
        if retryPending || retryTask != nil {
            retryPending = true
            retryTask?.cancel()
            retryTask = nil
        }
        if let started = connectTimeoutStartedAt {
            pausedConnectRemaining = max(0.2, connectTimeoutDuration - clock.now().timeIntervalSince(started))
        }
        if let started = setupWatchdogStartedAt, !setupComplete {
            pausedSetupRemaining = max(0.2, setupWatchdogDuration - clock.now().timeIntervalSince(started))
        }
        if let started = firstFrameWatchdogStartedAt, tilesDrawnSinceConnect == 0 {
            pausedFirstFrameRemaining = max(0.2, firstFrameWatchdogDuration - clock.now().timeIntervalSince(started))
        }
        connectToTimeoutTask?.cancel()
        setupTimeoutTask?.cancel()
        firstFrameWatchdogTask?.cancel()
        note("Paused connection timers while the app is in the background")
    }

    private func resumeConnectWork() {
        guard connectPaused else { return }
        connectPaused = false
        note("Resumed connection timers")
        if retryPending, !userEnded {
            scheduleRetry(after: 0.05)
            return
        }
        if let remaining = pausedConnectRemaining, let current = pending.keys.sorted().first {
            pausedConnectRemaining = nil
            startConnectTimeout(conv: current, timeout: remaining)
        }
        if let remaining = pausedSetupRemaining, !setupComplete, !connectionFailed, !userEnded {
            pausedSetupRemaining = nil
            startSetupWatchdog(generation: connectGeneration, timeout: remaining)
        }
        if let remaining = pausedFirstFrameRemaining, tilesDrawnSinceConnect == 0, selectedDisplay != nil {
            pausedFirstFrameRemaining = nil
            startFirstFrameWatchdog(after: remaining)
        }
    }

    private func startFirstFrameWatchdog(after delay: TimeInterval? = nil) {
        guard setupComplete, tilesDrawnSinceConnect == 0, selectedDisplay != nil, !userEnded, !connectionFailed else { return }
        firstFrameWatchdogTask?.cancel()
        let wait = delay ?? activeFirstFrameWait
        firstFrameWatchdogStartedAt = clock.now()
        firstFrameWatchdogDuration = wait
        let generation = connectGeneration
        firstFrameWatchdogTask = Task { [weak self] in
            guard let self else { return }
            await self.clock.sleep(seconds: wait)
            guard !Task.isCancelled else { return }
            guard generation == self.connectGeneration, !self.userEnded, !self.connectionFailed else { return }
            guard self.tilesDrawnSinceConnect == 0 else { return }
            if self.connectPaused { return }
            if SessionConnectPolicy.shouldRetryFirstFrame(
                retriesUsed: self.firstFrameRetriesUsed,
                tilesDrawn: self.tilesDrawnSinceConnect
            ) {
                self.firstFrameRetriesUsed += 1
                self.status = SessionConnectPolicy.requestingScreenAgainStatus
                self.note("First-frame watchdog retry \(self.firstFrameRetriesUsed)")
                DiagnosticsLog.shared.warning(
                    "screen",
                    "No screen tile drawn; resending grab, continuous send, and full frame",
                    details: "retry=\(self.firstFrameRetriesUsed) binaryFrames=\(self.binaryFramesReceived)"
                )
                await self.resendScreenRequests()
                guard self.tilesDrawnSinceConnect == 0, !Task.isCancelled else { return }
                self.startFirstFrameWatchdog()
                return
            }
            guard self.setupComplete else {
                self.note("First-frame watchdog waited; connect is still pending")
                return
            }
            self.failConnection(
                SessionConnectPolicy.setupTimedOutStatus,
                diagnostic: "No screen tile after first-frame retries binaryFrames=\(self.binaryFramesReceived)"
            )
        }
    }

    private func cancelFirstFrameWatchdog() {
        firstFrameWatchdogTask?.cancel()
        firstFrameWatchdogTask = nil
        firstFrameWatchdogStartedAt = nil
        pausedFirstFrameRemaining = nil
    }

    private func noteFirstTileDrawn() {
        tilesDrawnSinceConnect += 1
        guard tilesDrawnSinceConnect == 1 else { return }
        cancelFirstFrameWatchdog()
        if status == SessionConnectPolicy.waitingForScreenStatus
            || status == SessionConnectPolicy.requestingScreenAgainStatus {
            status = "Connected"
        }
        note("First screen tile drawn")
    }

    private func bufferEarlyFrame(_ frame: PendingScreenFrame) {
        if pendingEarlyFrames.count >= SessionConnectPolicy.earlyFrameLimit {
            pendingEarlyFrames.removeFirst()
            earlyFramesDropped += 1
        }
        pendingEarlyFrames.append(frame)
        DiagnosticsLog.shared.log(
            "screen",
            "Buffered early screen frame",
            severity: .info,
            details: "buffered=\(pendingEarlyFrames.count) dropped=\(earlyFramesDropped)"
        )
    }

    private func replayEarlyFrames() {
        let frames = pendingEarlyFrames
        pendingEarlyFrames.removeAll()
        guard !frames.isEmpty else { return }
        note("Replaying \(frames.count) early screen frames dropped=\(earlyFramesDropped)")
        DiagnosticsLog.shared.log(
            "screen",
            "Replaying early screen frames",
            severity: .info,
            details: "replayed=\(frames.count) dropped=\(earlyFramesDropped)"
        )
        for frame in frames {
            switch frame {
            case .binary(let data):
                drawBinaryFrame(data, started: Date(), gapMs: 0)
            case .jsonTile(let payload):
                drawJSONTile(payload)
            }
        }
        publishFramebuffer(force: true)
    }
}
