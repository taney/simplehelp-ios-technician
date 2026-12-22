import SwiftUI

struct NativeTerminalView: View {
    @ObservedObject var session: SessionClient
    @ObservedObject var terminal: ANSITerminal
    @State private var keyboardVisible = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(statusPill)
                    .font(.caption2.monospaced())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.secondary.opacity(0.25), in: Capsule())
                Spacer()
                Button("Restart Shell") {
                    session.restartTerminal()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color.black.opacity(0.85))

            GeometryReader { proxy in
                let cols = max(Int(proxy.size.width / (terminal.fontSize * 0.62)), 20)
                let rows = max(Int(proxy.size.height / (terminal.fontSize * 1.25)), 8)
                ScrollView([.horizontal, .vertical]) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(0..<terminal.rows, id: \.self) { row in
                            HStack(spacing: 0) {
                                ForEach(0..<terminal.cols, id: \.self) { col in
                                    let cell = terminal.grid[row][col]
                                    Text(String(cell.character))
                                        .font(.system(size: terminal.fontSize, design: .monospaced))
                                        .foregroundStyle(cell.foreground)
                                        .frame(width: terminal.fontSize * 0.62, height: terminal.fontSize * 1.25)
                                        .background(cell.background)
                                }
                            }
                        }
                    }
                }
                .background(Color.black)
                .onAppear {
                    session.startTerminalIfNeeded()
                    session.resizeTerminal(rows: rows, cols: cols)
                    keyboardVisible = true
                }
                .onTapGesture { keyboardVisible = true }
                .onChange(of: proxy.size) { _, size in
                    let nextCols = max(Int(size.width / (terminal.fontSize * 0.62)), 20)
                    let nextRows = max(Int(size.height / (terminal.fontSize * 1.25)), 8)
                    session.resizeTerminal(rows: nextRows, cols: nextCols)
                }
            }

            HStack(spacing: 8) {
                termKey("Ctrl+C") { session.sendTerminal("\u{03}") }
                termKey("Tab") { session.sendTerminal("\t") }
                termKey("Esc") { session.sendTerminal("\u{1B}") }
                termKey("Up") { session.sendTerminal("\u{1B}[A") }
                termKey("Down") { session.sendTerminal("\u{1B}[B") }
                termKey("A+") { terminal.fontSize = min(22, terminal.fontSize + 1) }
                termKey("A-") { terminal.fontSize = max(10, terminal.fontSize - 1) }
                Spacer()
                Button("Keyboard") { keyboardVisible.toggle() }
                    .buttonStyle(.bordered)
            }
            .padding(8)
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
            keyboardVisible = true
            session.startTerminalIfNeeded()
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
    }
}
