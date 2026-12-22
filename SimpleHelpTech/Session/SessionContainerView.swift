import SwiftUI

struct SessionContainerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let launch: SessionLaunch

    @StateObject private var controller = SessionWebController()
    @State private var hudCollapsed = false
    @State private var trackpadEnabled = true
    @State private var fullscreen = false
    @State private var modifiers = StickyModifiers()
    @State private var showPaste = false
    @State private var pasteText = ""

    var body: some View {
        ZStack(alignment: .bottom) {
            SessionWebView(controller: controller)
                .ignoresSafeArea()

            if trackpadEnabled && controller.isSessionPage {
                TrackpadOverlay(
                    onMove: { delta in
                        let dx = Double(delta.width) / 420.0
                        let dy = Double(delta.height) / 420.0
                        controller.evaluate(SessionBridge.moveCursor(dx: dx, dy: dy))
                    },
                    onTap: {
                        controller.evaluate(SessionBridge.click(button: 0, count: 1))
                    },
                    onDoubleTap: {
                        controller.evaluate(SessionBridge.click(button: 0, count: 2))
                    },
                    onRightClick: {
                        controller.evaluate(SessionBridge.click(button: 2, count: 1))
                    },
                    onScroll: { amount in
                        controller.evaluate(SessionBridge.scroll(amount))
                    }
                )
                .padding(.bottom, hudCollapsed ? 56 : 168)
                .ignoresSafeArea(edges: .top)
            }

            VStack(spacing: 0) {
                if !fullscreen {
                    topBar
                }
                Spacer()
                if controller.isLoading {
                    ProgressView("Loading WebTech…")
                        .padding(12)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.bottom, 12)
                }
                SessionHUDView(
                    controller: controller,
                    collapsed: $hudCollapsed,
                    trackpadEnabled: $trackpadEnabled,
                    fullscreen: $fullscreen,
                    modifiers: $modifiers,
                    onPaste: { showPaste = true }
                )
            }
        }
        .background(Color.black)
        .statusBarHidden(fullscreen)
        .onAppear {
            let url: URL
            let preferTerminal: Bool
            switch launch.kind {
            case .console:
                url = model.settings.technicianConsoleURL()
                preferTerminal = false
                trackpadEnabled = false
            case .remote(let targetID, let terminal):
                url = model.settings.sessionURL(targetID: targetID)
                preferTerminal = terminal
            }
            controller.load(url, preferTerminal: preferTerminal)
        }
        .task {
            while !Task.isCancelled {
                await controller.refreshSessionState()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .sheet(isPresented: $showPaste) {
            NavigationStack {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Send text to the remote session as typed keys.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    TextEditor(text: $pasteText)
                        .padding(8)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                    Spacer()
                }
                .padding()
                .navigationTitle("Paste Text")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showPaste = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Send") {
                            controller.evaluate(SessionBridge.paste(pasteText))
                            pasteText = ""
                            showPaste = false
                        }
                        .disabled(pasteText.isEmpty)
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private var topBar: some View {
        HStack {
            Button("Close") { dismiss() }
            Spacer()
            Text(launch.title)
                .font(.headline)
                .lineLimit(1)
            Spacer()
            Button {
                controller.reload()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }
}
