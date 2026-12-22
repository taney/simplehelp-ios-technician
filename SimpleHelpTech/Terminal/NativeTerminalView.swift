import SwiftUI

struct NativeTerminalView: View {
    @ObservedObject var session: SessionClient
    @ObservedObject var terminal: ANSITerminal
    var compact: Bool = false
    @State private var keyboardVisible = false
    @State private var resizeWork: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(statusPill)
                    .font(.caption2.monospaced())
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.secondary.opacity(0.25), in: Capsule())
                Button("Restart") {
                    session.restartTerminal()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 56)
            }
            .padding(.leading, 8)
            .padding(.trailing, 56)
            .padding(.vertical, 6)
            .background(Color(.secondarySystemBackground))

            GeometryReader { proxy in
                let grid = TerminalMetrics.grid(for: proxy.size, fontSize: terminal.fontSize)
                let glyph = TerminalMetrics.glyphSize(fontSize: terminal.fontSize)
                ScrollView([.horizontal, .vertical]) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(0..<terminal.rows, id: \.self) { row in
                            HStack(spacing: 0) {
                                ForEach(0..<terminal.cols, id: \.self) { col in
                                    let cell = terminal.grid[row][col]
                                    Text(String(cell.character))
                                        .font(.system(size: terminal.fontSize, design: .monospaced))
                                        .foregroundStyle(cell.foreground)
                                        .lineLimit(1)
                                        .frame(width: glyph.width, height: glyph.height)
                                        .background(cell.background)
                                }
                            }
                            .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                }
                .background(Color.black)
                .onAppear {
                    applyCompactFontIfNeeded()
                    session.startTerminalIfNeeded()
                    scheduleResize(rows: grid.rows, cols: grid.cols)
                    keyboardVisible = true
                }
                .onTapGesture { keyboardVisible = true }
                .onChange(of: proxy.size) { _, size in
                    let next = TerminalMetrics.grid(for: size, fontSize: terminal.fontSize)
                    scheduleResize(rows: next.rows, cols: next.cols)
                }
                .onChange(of: terminal.fontSize) { _, size in
                    let next = TerminalMetrics.grid(for: proxy.size, fontSize: size)
                    scheduleResize(rows: next.rows, cols: next.cols)
                }
                .onChange(of: compact) { _, _ in
                    applyCompactFontIfNeeded()
                    let next = TerminalMetrics.grid(for: proxy.size, fontSize: terminal.fontSize)
                    scheduleResize(rows: next.rows, cols: next.cols)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    termKey("Ctrl+C") { session.sendTerminal("\u{03}") }
                    termKey("Tab") { session.sendTerminal("\t") }
                    termKey("Esc") { session.sendTerminal("\u{1B}") }
                    termKey("Up") { session.sendTerminal("\u{1B}[A") }
                    termKey("Down") { session.sendTerminal("\u{1B}[B") }
                    termKey("A+") { terminal.fontSize = min(22, terminal.fontSize + 1) }
                    termKey("A-") { terminal.fontSize = max(10, terminal.fontSize - 1) }
                    termKey("Keyboard") { keyboardVisible.toggle() }
                }
                .padding(8)
            }
            .background(.ultraThinMaterial)
        }
        .background(
            KeyboardCaptureView(
                session: session,
                modifiers: .constant(StickyModifiers()),
                terminalMode: true,
                wantsFocus: keyboardVisible
            )
            .opacity(0.01)
        )
        .onAppear {
            applyCompactFontIfNeeded()
            keyboardVisible = true
            session.startTerminalIfNeeded()
        }
        .onDisappear {
            resizeWork?.cancel()
        }
    }

    private var statusPill: String {
        let shell = session.terminalShell == 0 ? session.osKind.terminalShell : session.terminalShell
        return "shell=\(shell) · \(session.terminalBytesReceived) bytes"
    }

    private func termKey(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.bordered)
            .controlSize(.small)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }

    private func applyCompactFontIfNeeded() {
        if compact, terminal.fontSize > 11 {
            terminal.fontSize = 11
        }
    }

    private func scheduleResize(rows: Int, cols: Int) {
        resizeWork?.cancel()
        resizeWork = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            session.resizeTerminal(rows: rows, cols: cols)
        }
    }
}
