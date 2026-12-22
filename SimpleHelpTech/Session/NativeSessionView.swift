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
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .foregroundStyle(.white)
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
    @State private var showKeyboard = false
    @State private var modifiers = StickyModifiers()
    @State private var machinePassword = ""
    @State private var rememberMachinePassword = true
    @State private var lastInteraction = Date()
    @State private var splitRatio: CGFloat = 0.58
    @State private var splitDragStart: CGFloat?
    @State private var showMainMenu = false
    @State private var fitMode = true
    @Environment(AppModel.self) private var model

    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width >= 900 || horizontalSizeClass == .regular
            let chromeExclusion = SessionChrome.exclusionRect(in: proxy.size, expanded: toolbarExpanded)
            ZStack {
                Color.black.ignoresSafeArea()
                    .allowsHitTesting(false)
                sessionContent(size: proxy.size, wide: wide, chromeExclusion: chromeExclusion)

                if session.framebufferImage == nil && !session.needsMachinePassword && session.layoutMode == .desktop {
                    connectingOverlay
                }

                if session.needsMachinePassword {
                    passwordSheet
                }
            }
            .overlay(alignment: .topTrailing) {
                sessionToolbar(wide: wide, width: proxy.size.width)
                    .padding(.top, 10)
                    .padding(.trailing, 10)
                    .zIndex(10)
            }
        }
        .statusBarHidden(true)
        .sheet(isPresented: $showClipboard) {
            clipboardSheet
                .presentationBackground(Color(red: 0.09, green: 0.11, blue: 0.15))
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showDiagnostics) {
            DiagnosticsView()
                .presentationBackground(Color(red: 0.09, green: 0.11, blue: 0.15))
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showMainMenu) {
            SessionMainMenuView(session: session)
                .environment(model)
                .presentationBackground(Color(red: 0.09, green: 0.11, blue: 0.15))
                .preferredColorScheme(.dark)
        }
        .onReceive(Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()) { _ in
            if toolbarExpanded, Date().timeIntervalSince(lastInteraction) > 3.5 {
                withAnimation(.easeInOut(duration: 0.2)) { toolbarExpanded = false }
            }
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
    private func sessionContent(size: CGSize, wide: Bool, chromeExclusion: CGRect) -> some View {
        switch session.layoutMode {
        case .split:
            let widths = SessionChrome.splitWidths(total: size.width, ratio: splitRatio)
            HStack(spacing: 0) {
                canvasStack(chromeExclusion: chromeExclusion)
                    .frame(width: widths.desktop)
                splitDivider(totalWidth: size.width)
                NativeTerminalView(session: session, terminal: session.terminal, compact: true)
                    .frame(width: widths.terminal)
            }
        case .terminal:
            NativeTerminalView(session: session, terminal: session.terminal)
        case .desktop:
            canvasStack(chromeExclusion: chromeExclusion)
        }
    }

    private func canvasStack(chromeExclusion: CGRect) -> some View {
        ZStack(alignment: .bottom) {
            RemoteCanvasView(session: session, fitToken: fitToken, oneToOneToken: oneToOneToken, chromeExclusion: chromeExclusion)
                .ignoresSafeArea()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            KeyboardCaptureView(session: session, modifiers: $modifiers, terminalMode: false, wantsFocus: showKeyboard)
                .frame(width: 1, height: 1)
                .opacity(0.02)
                .allowsHitTesting(false)
            if showKeyboard {
                accessoryBar
            }
        }
    }

    @ViewBuilder
    private func sessionToolbar(wide: Bool, width: CGFloat) -> some View {
        if toolbarExpanded {
            floatingPill(wide: wide, width: width)
        } else {
            HStack(spacing: 8) {
                Button {
                    showMainMenu = true
                } label: {
                    Label("Menu", systemImage: "line.3.horizontal")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open main menu")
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
    }

    private func floatingPill(wide: Bool, width: CGFloat) -> some View {
        VStack(alignment: .trailing, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    pillButton(session.inputMode == .trackpad ? "Trackpad" : "Touch", session.inputMode == .trackpad ? "rectangle.and.hand.point.up.left" : "hand.tap") {
                        session.inputMode = session.inputMode == .trackpad ? .direct : .trackpad
                    }
                    pillButton("Keyboard", "keyboard") { showKeyboard.toggle() }
                    pillButton("CAD", "lock.rectangle") {
                        session.sendCAD()
                        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                    }
                    pillButton("Menu", "line.3.horizontal") { showMainMenu = true }
                    pillButton(fitMode ? "Fit" : "Zoom", fitMode ? "arrow.up.left.and.arrow.down.right" : "plus.magnifyingglass") {
                        if fitMode {
                            oneToOneToken += 1
                            fitMode = false
                        } else {
                            fitToken += 1
                            fitMode = true
                        }
                    }
                    pillButton("1:1", "1.magnifyingglass") {
                        oneToOneToken += 1
                        fitMode = false
                    }
                    pillButton(session.layoutMode == .terminal ? "Desktop" : "Terminal", "terminal") {
                        if session.layoutMode == .terminal {
                            session.showDesktop()
                        } else {
                            session.openTerminal()
                        }
                    }
                    pillButton(session.layoutMode == .split ? "Unsplit" : "Split", "rectangle.split.2x1") {
                        if session.layoutMode == .split {
                            session.showDesktop()
                        } else {
                            session.openSplitTerminal()
                        }
                    }
                    Menu {
                        Button("Clipboard") { showClipboard = true }
                        Button("Ctrl+Alt+Del") {
                            session.sendCAD()
                            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                        }
                        Button(session.layoutMode == .terminal ? "Show Desktop" : "Terminal") {
                            if session.layoutMode == .terminal {
                                session.showDesktop()
                            } else {
                                session.openTerminal()
                            }
                        }
                        Button(session.layoutMode == .split ? "Exit Split" : "Split Desktop + Terminal") {
                            if session.layoutMode == .split {
                                session.showDesktop()
                            } else {
                                session.openSplitTerminal()
                            }
                        }
                        if session.displays.count > 1 {
                            ForEach(session.displays) { display in
                                Button(display.title) { session.selectDisplay(display.index) }
                            }
                        }
                        Button("Diagnostics") { showDiagnostics = true }
                        Button("Main Menu") { showMainMenu = true }
                        Button("Return to Console") {
                            model.closeSessionUI()
                        }
                        Button("Disconnect", role: .destructive) {
                            if let local = model.localSessions.first(where: { $0.targetID == session.launch.targetID }) {
                                model.endLocalSession(local)
                            } else {
                                session.endSession()
                            }
                            dismiss()
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle.fill")
                            .font(.title3)
                            .padding(8)
                    }
                }
                .padding(8)
            }
            .frame(maxWidth: min(width - 16, 640), maxHeight: 44)
            .background(.ultraThinMaterial, in: Capsule())

            Text(session.cadStatus.isEmpty ? (session.machineTitle.isEmpty ? session.status : session.machineTitle) : session.cadStatus)
                .font(.caption2)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.ultraThinMaterial, in: Capsule())
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .onTapGesture { bumpHUD() }
    }

    private var accessoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                key("Esc") { session.sendMappedKey(JavaKeyMapper.escape, pressed: true, modifier: modifiers.mask, andRelease: true) }
                key("Tab") { session.sendMappedKey(JavaKeyMapper.tab, pressed: true, modifier: modifiers.mask, andRelease: true) }
                toggle("Ctrl", modifiers.ctrl) { modifiers.ctrl.toggle() }
                toggle("Alt", modifiers.alt) { modifiers.alt.toggle() }
                toggle(session.osKind.superKeyLabel, modifiers.meta) {
                    if modifiers.meta {
                        modifiers.meta = false
                        session.setSuperKeyLatched(false)
                    } else {
                        modifiers.meta = true
                        session.setSuperKeyLatched(true)
                    }
                }
                key("←") { session.sendMappedKey(JavaKeyMapper.left, pressed: true, modifier: modifiers.mask, andRelease: true) }
                key("↑") { session.sendMappedKey(JavaKeyMapper.up, pressed: true, modifier: modifiers.mask, andRelease: true) }
                key("↓") { session.sendMappedKey(JavaKeyMapper.down, pressed: true, modifier: modifiers.mask, andRelease: true) }
                key("→") { session.sendMappedKey(JavaKeyMapper.right, pressed: true, modifier: modifiers.mask, andRelease: true) }
                key("CAD") {
                    session.sendCAD()
                    UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                }
                key(session.osKind.superKeyLabel) { session.tapSuperKey() }
                ForEach(1...12, id: \.self) { index in
                    key("F\(index)") { session.sendMappedKey(111 + index, pressed: true, modifier: modifiers.mask, andRelease: true) }
                }
            }
            .padding(10)
        }
        .background(.ultraThinMaterial)
    }

    private var clipboardSheet: some View {
        NavigationStack {
            List {
                Section {
                    clipboardAction("Send", icon: "arrow.up.doc") { session.sendClipboard(paste: false) }
                    clipboardAction("Send & Paste", icon: "doc.on.clipboard") { session.sendClipboard(paste: true) }
                    clipboardAction("Fetch", icon: "arrow.down.doc") { session.fetchClipboard() }
                }
                Section("Local clipboard") {
                    Text(localClipboardPreview)
                        .font(.footnote)
                        .foregroundStyle(.white)
                        .textSelection(.enabled)
                }
                if !session.clipboardText.isEmpty {
                    Section("Remote clipboard") {
                        Text(session.clipboardText)
                            .font(.footnote)
                            .foregroundStyle(.white)
                            .textSelection(.enabled)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color(red: 0.09, green: 0.11, blue: 0.15))
            .navigationTitle("Clipboard")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { showClipboard = false }
                        .foregroundStyle(.white)
                }
            }
            .toolbarBackground(Color(red: 0.09, green: 0.11, blue: 0.15), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
        }
        .presentationDetents([.medium])
        .presentationBackground(Color(red: 0.09, green: 0.11, blue: 0.15))
        .preferredColorScheme(.dark)
    }

    private var localClipboardPreview: String {
        let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? "Clipboard is empty" : text
    }

    private func clipboardAction(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(title)
                    .foregroundStyle(.white)
                Spacer()
            }
        }
        .listRowBackground(Color(red: 0.14, green: 0.17, blue: 0.22))
    }

    private var connectingOverlay: some View {
        VStack(spacing: 12) {
            if !session.connectionFailed {
                ProgressView()
                    .tint(.white)
            }
            Text(session.connectionFailed ? "Could not connect" : "Connecting to \(session.launch.title)…")
                .font(.headline)
            Text(session.status)
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            if let last = session.progressLog.last {
                Text(last)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            HStack {
                if session.connectionFailed {
                    Button("Retry") { session.connect() }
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

    private func key(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(.bordered).controlSize(.small)
    }

    private func toggle(_ title: String, _ on: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.borderedProminent)
            .tint(on ? Color.accentColor : Color.gray.opacity(0.4))
            .controlSize(.small)
    }

    private func splitDivider(totalWidth: CGFloat) -> some View {
        Rectangle()
            .fill(Color.white.opacity(0.18))
            .frame(width: 10)
            .overlay {
                Capsule()
                    .fill(Color.white.opacity(0.7))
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

    private func bumpHUD() {
        lastInteraction = Date()
        withAnimation(.easeInOut(duration: 0.2)) { toolbarExpanded = true }
    }
}

@MainActor
final class SessionHolder: ObservableObject {
    @Published var session: SessionClient?
}
