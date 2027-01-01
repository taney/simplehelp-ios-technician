import Combine
import SwiftUI
import UIKit

struct NativeSessionView: View {
    @Environment(AppModel.self) private var model
    let launch: SessionLaunch
    @StateObject private var sessionHolder = SessionHolder()

    var body: some View {
        Group {
            if let session = sessionHolder.session {
                SessionHostView(session: session)
            } else {
                connectingPlaceholder
            }
        }
        .onAppear {
            DiagnosticsLog.shared.log("session", "Presenting session for \(launch.title) target=\(launch.targetID)")
            sessionHolder.session = model.sessionClient(for: launch)
        }
    }

    private var connectingPlaceholder: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("Connecting to \(launch.title)…")
                .font(.headline)
            Text("Opening session WebSocket")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(AppVersion.label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }
}

struct SessionHostView: View {
    @ObservedObject var session: SessionClient
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var fitToken = 0
    @State private var oneToOneToken = 0
    @State private var toolbarExpanded = true
    @State private var showClipboard = false
    @State private var showDiagnostics = false
    @State private var logCopyConfirmation = ""
    @State private var showKeyboard = false
    @State private var modifiers = StickyModifiers()
    @State private var machinePassword = ""
    @State private var rememberMachinePassword = true
    @State private var lastInteraction = Date()
    @State private var splitRatio: CGFloat = 0.58
    @State private var splitDragStart: CGFloat?
    @State private var showMainMenu = false
    @State private var fitMode = true
    @State private var keyboardOverlap: CGFloat = 0
    @State private var shortcutPreferences = ShortcutBarStore.load()
    @State private var toolbarPreferences = SessionToolbarStore.load()
    @State private var showShortcutCustomize = false
    @State private var showToolbarCustomize = false
    @State private var confirmUnlockViewOnly = false
    @State private var showFileTransfer = false
    @State private var confirmRestart = false
    @State private var showSessionMenu = false
    @State private var sessionAppearedAt = Date.distantPast
    @Environment(AppModel.self) private var model

    var body: some View {
        let _ = model.consoleTick
        GeometryReader { proxy in
            let wide = proxy.size.width >= 900 || horizontalSizeClass == .regular
            let showsMenuTitle = SessionHUDLayout.showsMenuTitle(
                containerWidth: proxy.size.width,
                regularSizeClass: horizontalSizeClass == .regular
            )
            let toolbarWidth = SessionHUDLayout.toolbarMaxWidth(
                containerWidth: proxy.size.width,
                showsMenuTitle: showsMenuTitle
            )
            let chromeExclusions = SessionChrome.exclusionRects(in: proxy.size, expanded: toolbarExpanded)
            ZStack {
                Color.black.ignoresSafeArea()
                    .allowsHitTesting(false)
                sessionContent(size: proxy.size, wide: wide, chromeExclusions: chromeExclusions)

                SessionConnectingOverlay(session: session, live: session.live, hidden: session.needsMachinePassword || session.layoutMode != .desktop)

                if session.needsMachinePassword {
                    passwordSheet
                }
            }
            .overlay(alignment: .top) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 8) {
                        menuButton(showsTitle: showsMenuTitle)
                        Spacer(minLength: 8)
                        sessionToolbar(wide: wide, width: toolbarWidth)
                    }
                    if model.localSessions.count > 1 {
                        sessionSwitcher
                    }
                }
                .padding(.top, 10)
                .padding(.horizontal, 10)
                .zIndex(10)
            }
            .overlay(alignment: .topTrailing) {
                SessionTelemetryOverlay(live: session.live, statusCaption: statusCaption)
                    .padding(.top, toolbarExpanded ? 58 : 52)
                    .padding(.trailing, 10)
                    .zIndex(11)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .top) {
                if session.isViewOnly {
                    Button {
                        confirmUnlockViewOnly = true
                    } label: {
                        Label("View-Only · Tap to take control", systemImage: "eye.fill")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, toolbarExpanded ? 62 : 56)
                    .accessibilityLabel("View-Only is on. Tap to allow control.")
                }
            }
            .confirmationDialog("Allow remote control?", isPresented: $confirmUnlockViewOnly, titleVisibility: .visible) {
                Button("Unlock Control") { session.setViewOnly(false) }
                Button("Keep View-Only", role: .cancel) {}
            } message: {
                Text("View-Only blocks mouse, keyboard, shortcuts, and paste until you unlock control.")
            }
        }
        .statusBarHidden(true)
        .onAppear { sessionAppearedAt = Date() }
        .sheet(isPresented: $showClipboard) {
            ClipboardVaultSheet(session: session) {
                showClipboard = false
            }
            .environment(model)
        }
        .fullScreenCover(isPresented: $showDiagnostics) {
            DiagnosticsView()
        }
        .sheet(isPresented: $showMainMenu) {
            SessionMainMenuView(session: session)
                .environment(model)
        }
        .sheet(isPresented: $showShortcutCustomize) {
            ShortcutCustomizeView(preferences: $shortcutPreferences)
        }
        .sheet(isPresented: $showToolbarCustomize) {
            ToolbarCustomizeView(preferences: $toolbarPreferences)
        }
        .sheet(isPresented: $showSessionMenu) {
            sessionMenuSheet
        }
        .sheet(isPresented: $showFileTransfer) {
            FileTransferSheet(session: session)
        }
        .alert("Restart \(session.machineTitle.isEmpty ? session.launch.title : session.machineTitle)?", isPresented: $confirmRestart) {
            Button("Cancel", role: .cancel) {}
            Button("Restart Machine", role: .destructive) {
                session.rebootRemoteMachine()
            }
            Button("Restart via Terminal") {
                session.sendTerminalRestartFallback()
            }
        } message: {
            Text(RemoteRestart.confirmationMessage(machineName: session.machineTitle.isEmpty ? session.launch.title : session.machineTitle))
        }
        .task(id: session.launch.targetID) {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                let menuOpen = sessionChromeMenuOpen
                if SessionToolbarPolicy.shouldKeepExpanded(
                    sessionReady: session.isSessionReady,
                    connectionFailed: session.connectionFailed,
                    menuOpen: menuOpen
                ) {
                    if !toolbarExpanded {
                        toolbarExpanded = true
                    }
                    continue
                }
                if toolbarExpanded, SessionToolbarPolicy.shouldAutoHide(
                    sessionReady: session.isSessionReady,
                    connectionFailed: session.connectionFailed,
                    menuOpen: menuOpen,
                    idleFor: Date().timeIntervalSince(lastInteraction)
                ) {
                    withAnimation(.easeInOut(duration: 0.2)) { toolbarExpanded = false }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { notification in
            keyboardOverlap = Self.keyboardOverlap(from: notification)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardOverlap = 0
        }
        .onChange(of: session.isTerminated) { _, terminated in
            if terminated {
                if let local = model.localSessions.first(where: { $0.targetID == session.launch.targetID }) {
                    model.endLocalSession(local)
                }
                dismiss()
            }
        }
    }

    @ViewBuilder
    private func sessionContent(size: CGSize, wide: Bool, chromeExclusions: [CGRect]) -> some View {
        switch session.layoutMode {
        case .split:
            let widths = SessionChrome.splitWidths(total: size.width, ratio: splitRatio)
            HStack(spacing: 0) {
                canvasStack(chromeExclusions: chromeExclusions)
                    .frame(width: widths.desktop)
                splitDivider(totalWidth: size.width)
                NativeTerminalView(session: session, terminal: session.terminal, compact: true)
                    .frame(width: widths.terminal)
            }
        case .terminal:
            NativeTerminalView(session: session, terminal: session.terminal)
        case .desktop:
            canvasStack(chromeExclusions: chromeExclusions)
        }
    }

    private func canvasStack(chromeExclusions: [CGRect]) -> some View {
        ZStack(alignment: .bottom) {
            RemoteCanvasView(
                session: session,
                live: session.live,
                fitToken: fitToken,
                oneToOneToken: oneToOneToken,
                chromeExclusions: chromeExclusions,
                keyboardOverlap: showKeyboard ? keyboardOverlap + shortcutBarHeight : 0
            )
                .ignoresSafeArea()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            KeyboardCaptureView(session: session, modifiers: $modifiers, terminalMode: false, wantsFocus: showKeyboard)
                .frame(width: 1, height: 1)
                .opacity(0.02)
                .allowsHitTesting(false)
            if showKeyboard || shortcutPreferences.visibleFromHUD {
                ShortcutBarView(
                    session: session,
                    modifiers: $modifiers,
                    preferences: $shortcutPreferences,
                    onCustomize: { showShortcutCustomize = true },
                    onHide: {
                        showKeyboard = false
                        shortcutPreferences.visibleFromHUD = false
                        ShortcutBarStore.save(shortcutPreferences)
                    }
                )
                .padding(.bottom, showKeyboard ? 0 : 0)
                .opacity(session.isViewOnly ? 0.45 : 1)
            }
        }
    }

    private var shortcutBarHeight: CGFloat {
        shortcutPreferences.collapsed ? 40 : 52
    }

    @ViewBuilder
    private func sessionToolbar(wide: Bool, width: CGFloat) -> some View {
        if toolbarExpanded {
            floatingPill(wide: wide, width: width)
        } else {
            Button {
                bumpHUD()
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.body.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Show session toolbar")
        }
    }

    private func menuButton(showsTitle: Bool) -> some View {
        Button {
            showMainMenu = true
        } label: {
            Group {
                if showsTitle {
                    Label("Menu", systemImage: "line.3.horizontal")
                        .labelStyle(.titleAndIcon)
                } else {
                    Image(systemName: "line.3.horizontal")
                }
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, showsTitle ? 12 : 10)
            .padding(.vertical, 8)
            .frame(minWidth: showsTitle ? SessionHUDLayout.expandedMenuWidth : SessionHUDLayout.compactMenuWidth)
            .background(.ultraThinMaterial, in: Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("Open main menu")
    }

    private var sessionMenuSheet: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Button(role: .destructive) {
                    showSessionMenu = false
                    disconnectSession()
                } label: {
                    Text("Disconnect")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .padding()

                List {
                    Button("Clipboard") { showSessionMenu = false; showClipboard = true }
                    Button("Ctrl+Alt+Del") {
                        session.sendCAD()
                        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                    }
                    Button(session.layoutMode == .terminal ? "Show Desktop" : "Terminal") {
                        if session.layoutMode == .terminal { session.showDesktop() } else { session.openTerminal() }
                    }
                    Button(session.layoutMode == .split ? "Exit Split" : "Split Desktop + Terminal") {
                        if session.layoutMode == .split { session.showDesktop() } else { session.openSplitTerminal() }
                    }
                    ForEach(session.monitorChoices, id: \.storageKey) { choice in
                        Button(monitorMenuTitle(choice)) {
                            session.selectMonitor(choice)
                        }
                    }
                    if session.displays.count <= 1 {
                        Button("Refresh Displays") { session.refreshDisplays() }
                    }
                    ForEach(SessionQuality.allCases) { quality in
                        Button(quality.title) { session.setQuality(quality) }
                    }
                    Button("Customize Top Toolbar") { showSessionMenu = false; showToolbarCustomize = true }
                    Button("File Transfer") { showSessionMenu = false; showFileTransfer = true }
                    Button("Restart Machine", role: .destructive) { showSessionMenu = false; confirmRestart = true }
                    Button(logCopyConfirmation.isEmpty ? "Copy All Diagnostic Logs" : logCopyConfirmation) {
                        DiagnosticExport.refreshHeader(serverHost: model.settings.host)
                        UIPasteboard.general.string = DiagnosticsLog.shared.exportText()
                        let count = DiagnosticsLog.shared.copyLineCount()
                        logCopyConfirmation = "Copied \(count) lines"
                        DiagnosticsLog.shared.log("diagnostics", "Copied \(count) diagnostic lines from the session menu")
                    }
                    Button("View Diagnostic Logs") { showSessionMenu = false; showDiagnostics = true }
                    Button("Main Menu") { showSessionMenu = false; showMainMenu = true }
                    Text(AppVersion.label)
                        .foregroundStyle(.secondary)
                    Button("Return to Console") {
                        showSessionMenu = false
                        model.closeSessionUI()
                    }
                }
            }
            .navigationTitle("Session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { showSessionMenu = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func disconnectSession() {
        if let local = model.localSessions.first(where: { $0.targetID == session.launch.targetID }) {
            model.endLocalSession(local)
        } else {
            session.endSession()
        }
        dismiss()
    }

    private func floatingPill(wide: Bool, width: CGFloat) -> some View {
        VStack(alignment: .trailing, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(toolbarPreferences.visibleItems) { item in
                        toolbarControl(item)
                    }
                    Button {
                        bumpHUD()
                        showSessionMenu = true
                    } label: {
                        Image(systemName: "ellipsis.circle.fill")
                            .font(.title3)
                            .padding(8)
                    }
                    .accessibilityLabel("Session menu")
                }
                .padding(8)
            }
            .frame(width: min(width, 720), height: 44)
            .background(.ultraThinMaterial, in: Capsule())
        }
        .contentShape(Rectangle())
        .onTapGesture { bumpHUD() }
    }

    private var statusCaption: String {
        if !session.rebootStatus.isEmpty { return session.rebootStatus }
        if !session.cadStatus.isEmpty { return session.cadStatus }
        return session.machineTitle.isEmpty ? session.status : session.machineTitle
    }

    private var sessionSwitcher: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(model.localSessions) { item in
                    Button {
                        model.switchToSession(item)
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(item.targetID == session.launch.targetID ? Color.green : Color.orange)
                                .frame(width: 7, height: 7)
                            Text(item.title)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Close Session", role: .destructive) {
                            model.endLocalSession(item)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func toolbarControl(_ item: SessionToolbarItem) -> some View {
        switch item {
        case .inputMode:
            pillButton(session.inputMode == .trackpad ? "Trackpad" : "Touch", session.inputMode == .trackpad ? "rectangle.and.hand.point.up.left" : "hand.tap") {
                session.inputMode = session.inputMode == .trackpad ? .direct : .trackpad
            }
        case .viewOnly:
            Button {
                bumpHUD()
                if Date().timeIntervalSince(sessionAppearedAt) < 1.2 {
                    DiagnosticsLog.shared.log(
                        "input",
                        "Ignored View-Only toggle immediately after the session opened",
                        severity: .warning
                    )
                    return
                }
                session.setViewOnly(!session.isViewOnly)
            } label: {
                Label(session.isViewOnly ? "View-Only" : "Control", systemImage: session.isViewOnly ? "eye.fill" : "eye")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(session.isViewOnly ? Color.orange : Color.secondary)
            .controlSize(.small)
            .accessibilityLabel(session.isViewOnly ? "View-Only is on" : "Turn on View-Only")
        case .keyboard:
            pillButton("Keyboard", "keyboard") {
                showKeyboard.toggle()
                if showKeyboard {
                    shortcutPreferences.visibleFromHUD = true
                    ShortcutBarStore.save(shortcutPreferences)
                }
            }
            .disabled(session.isViewOnly)
            .opacity(session.isViewOnly ? 0.45 : 1)
        case .shortcuts:
            pillButton("Shortcuts", "command") {
                shortcutPreferences.visibleFromHUD.toggle()
                ShortcutBarStore.save(shortcutPreferences)
            }
            .disabled(session.isViewOnly)
            .opacity(session.isViewOnly ? 0.45 : 1)
        case .monitor:
            monitorSwitcher
        case .quality:
            qualitySwitcher
        case .cad:
            pillButton("CAD", "lock.rectangle") {
                session.sendCAD()
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            }
            .disabled(session.isViewOnly)
            .opacity(session.isViewOnly ? 0.45 : 1)
        case .clipboard:
            pillButton("Clipboard", "doc.on.clipboard") { showClipboard = true }
        case .files:
            pillButton("Files", "folder") { showFileTransfer = true }
        case .fit:
            pillButton(fitMode ? "Fit" : "Zoom", fitMode ? "arrow.up.left.and.arrow.down.right" : "plus.magnifyingglass") {
                if fitMode {
                    oneToOneToken += 1
                    fitMode = false
                } else {
                    fitToken += 1
                    fitMode = true
                }
            }
        case .oneToOne:
            pillButton("1:1", "1.magnifyingglass") {
                oneToOneToken += 1
                fitMode = false
            }
        case .terminal:
            pillButton(session.layoutMode == .terminal ? "Desktop" : "Terminal", "terminal") {
                if session.layoutMode == .terminal {
                    session.showDesktop()
                } else {
                    session.openTerminal()
                }
            }
        case .split:
            pillButton(session.layoutMode == .split ? "Unsplit" : "Split", "rectangle.split.2x1") {
                if session.layoutMode == .split {
                    session.showDesktop()
                } else {
                    session.openSplitTerminal()
                }
            }
        }
    }

    private var monitorSwitcher: some View {
        Menu {
            if session.displays.count > 1 {
                ForEach(session.monitorChoices, id: \.storageKey) { choice in
                    Button {
                        bumpHUD()
                        session.selectMonitor(choice)
                    } label: {
                        if session.monitorChoice == choice {
                            Label(monitorMenuTitle(choice), systemImage: "checkmark")
                        } else {
                            Text(monitorMenuTitle(choice))
                        }
                    }
                }
            } else if let display = session.displays.first {
                Text(display.title)
                Button("Refresh Displays") {
                    bumpHUD()
                    session.refreshDisplays()
                }
            } else {
                Text("No displays reported yet")
                Button("Refresh Displays") {
                    bumpHUD()
                    session.refreshDisplays()
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "display.2")
                Text(monitorSwitcherTitle)
                    .lineLimit(1)
            }
            .font(.caption.weight(.semibold))
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityLabel("Switch monitor")
    }

    private var monitorSwitcherTitle: String {
        if session.displays.count > 1 {
            return session.monitorChoice == .all ? "All" : session.monitorChoice.pillTitle
        }
        if let display = session.displays.first {
            return "Monitor 1 \(display.logicalBounds.width)×\(display.logicalBounds.height)"
        }
        return "Monitor 1"
    }

    private func monitorMenuTitle(_ choice: MonitorChoice) -> String {
        DisplayGeometry.display(for: choice, in: session.displays)?.title ?? choice.pillTitle
    }

    private var qualitySwitcher: some View {
        Menu {
            ForEach(SessionQuality.allCases) { quality in
                Button {
                    session.setQuality(quality)
                } label: {
                    if session.quality == quality {
                        Label(quality.title, systemImage: "checkmark")
                    } else {
                        Text(quality.title)
                    }
                }
            }
        } label: {
            Label(session.qualityPillTitle, systemImage: "speedometer")
                .font(.caption.weight(.semibold))
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityLabel("Session quality")
    }

    private var connectingOverlay: some View {
        VStack(spacing: 12) {
            if !session.connectionFailed {
                ProgressView()
            }
            Text(session.connectionFailed ? "Could not connect" : (session.isReconnecting ? "Reconnecting…" : session.status))
                .font(.headline)
            Text(session.connectionFailed ? session.status : "Connecting to \(session.launch.title)…")
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Text(AppVersion.label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            if let last = session.progressLog.last {
                Text(last)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            HStack {
                if session.connectionFailed {
                    Button("Reconnect") { session.reconnectFromUser() }
                        .buttonStyle(.borderedProminent)
                }
                Button("Close") {
                    if let local = model.localSessions.first(where: { $0.targetID == session.launch.targetID }) {
                        model.endLocalSession(local)
                    } else {
                        session.endSession()
                    }
                    dismiss()
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(20)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var passwordSheet: some View {
        VStack(spacing: 12) {
            Text("Machine Password")
                .font(.headline)
            if session.machinePasswordError {
                Text("The password was rejected. Try again.")
                    .foregroundStyle(.red)
                    .font(.caption)
            }
            SecureField("Password", text: $machinePassword)
                .textFieldStyle(.roundedBorder)
                .textContentType(.password)
            Toggle("Remember machine password", isOn: $rememberMachinePassword)
            Button("Continue") {
                session.submitMachinePassword(machinePassword, remember: rememberMachinePassword)
                machinePassword = ""
            }
            .buttonStyle(.borderedProminent)
        }
        .onAppear {
            rememberMachinePassword = true
            if machinePassword.isEmpty {
                machinePassword = session.rememberedMachinePassword
            }
        }
        .padding(20)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding()
    }

    private func pillButton(_ title: String, _ image: String, action: @escaping () -> Void) -> some View {
        Button(action: {
            bumpHUD()
            action()
        }) {
            Label(title, systemImage: image)
                .font(.caption.weight(.semibold))
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    private func splitDivider(totalWidth: CGFloat) -> some View {
        Rectangle()
            .fill(Color.primary.opacity(0.18))
            .frame(width: 10)
            .overlay {
                Capsule()
                    .fill(Color.primary.opacity(0.7))
                    .frame(width: 3, height: 42)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        if splitDragStart == nil { splitDragStart = splitRatio }
                        let start = splitDragStart ?? splitRatio
                        let next = (totalWidth * start + value.translation.width) / max(totalWidth, 1)
                        splitRatio = SessionChrome.clampSplitRatio(next)
                    }
                    .onEnded { _ in
                        splitDragStart = nil
                        session.resizeTerminal(rows: session.terminal.rows, cols: session.terminal.cols)
                    }
            )
            .accessibilityLabel("Resize desktop and terminal")
    }

    private var sessionChromeMenuOpen: Bool {
        showMainMenu || showSessionMenu || showClipboard || showDiagnostics
            || showShortcutCustomize || showToolbarCustomize || showFileTransfer
            || confirmRestart || confirmUnlockViewOnly || session.needsMachinePassword
    }

    private func bumpHUD() {
        lastInteraction = Date()
        if !toolbarExpanded {
            withAnimation(.easeInOut(duration: 0.2)) { toolbarExpanded = true }
        }
    }

    private static func keyboardOverlap(from notification: Notification) -> CGFloat {
        guard let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return 0 }
        let screen = UIScreen.main.bounds
        return max(screen.maxY - frame.minY, 0)
    }
}

@MainActor
final class SessionHolder: ObservableObject {
    @Published var session: SessionClient?
}

private struct SessionTelemetryOverlay: View {
    @ObservedObject var live: SessionLiveState
    var statusCaption: String

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 0) {
                Text(SessionHUDLayout.latencyText(latencyMs: live.performance.latencyMs))
                    .foregroundStyle(telemetryColor(SessionHUDLayout.latencyGrade(latencyMs: live.performance.latencyMs)))
                Text(" · ")
                    .foregroundStyle(.secondary)
                Text(SessionHUDLayout.frameRateText(framesPerSecond: live.performance.framesPerSecond))
                    .foregroundStyle(telemetryColor(SessionHUDLayout.frameRateGrade(framesPerSecond: live.performance.framesPerSecond, idle: live.performance.frameRateIdle)))
            }
            .font(.caption2.monospacedDigit())
            .lineLimit(1)
            .frame(width: SessionHUDLayout.telemetryPillWidth, alignment: .center)
            .padding(.vertical, 4)
            .background(.ultraThinMaterial, in: Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(live.performance.pillTitle)
            Text(statusCaption)
                .font(.caption2)
                .lineLimit(1)
                .frame(width: SessionHUDLayout.statusPillMaxWidth, alignment: .trailing)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.ultraThinMaterial, in: Capsule())
        }
    }

    private func telemetryColor(_ grade: SessionTelemetryGrade) -> Color {
        switch grade {
        case .good:
            return Color(red: 0.10, green: 0.48, blue: 0.22)
        case .fair:
            return Color(red: 0.62, green: 0.42, blue: 0.02)
        case .poor:
            return Color(red: 0.72, green: 0.12, blue: 0.12)
        case .unmeasured:
            return .secondary
        }
    }
}

private struct SessionConnectingOverlay: View {
    @ObservedObject var session: SessionClient
    @ObservedObject var live: SessionLiveState
    var hidden: Bool

    var body: some View {
        if !hidden && (live.framebufferImage == nil || session.connectionFailed || session.isReconnecting) {
            VStack(spacing: 12) {
                if !session.connectionFailed {
                    ProgressView()
                }
                Text(session.connectionFailed ? "Could not connect" : (session.isReconnecting ? "Reconnecting…" : session.status))
                    .font(.headline)
                Text(session.connectionFailed ? session.status : (session.isReconnecting ? "Keeping the last screen while the session reconnects" : "Connecting to \(session.launch.title)…"))
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                Text(AppVersion.label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if session.connectionFailed {
                    Button("Reconnect") { session.reconnectFromUser() }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(18)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
    }
}
