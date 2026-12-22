import SwiftUI

struct SessionHUDView: View {
    @ObservedObject var controller: SessionWebController
    @Binding var collapsed: Bool
    @Binding var trackpadEnabled: Bool
    @Binding var fullscreen: Bool
    @Binding var modifiers: StickyModifiers
    var onPaste: () -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: 10) {
            HStack {
                Spacer()
                Button {
                    withAnimation(.spring(duration: 0.25)) {
                        collapsed.toggle()
                    }
                } label: {
                    Image(systemName: collapsed ? "slider.horizontal.3" : "chevron.down")
                        .padding(10)
                        .background(.ultraThinMaterial, in: Circle())
                }
            }

            if !collapsed {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        toggleButton("Trackpad", systemImage: "rectangle.and.hand.point.up.left", isOn: trackpadEnabled) {
                            trackpadEnabled.toggle()
                        }
                        toggleButton("Fit", systemImage: "arrow.up.left.and.arrow.down.right", isOn: false) {
                            controller.evaluate(SessionBridge.fit)
                        }
                        toggleButton(fullscreen ? "Exit Full" : "Fullscreen", systemImage: fullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", isOn: fullscreen) {
                            fullscreen.toggle()
                        }
                        toggleButton("Reload", systemImage: "arrow.clockwise", isOn: false) {
                            controller.reload()
                        }
                    }
                    KeybarView(
                        modifiers: $modifiers,
                        onKey: { key, code in
                            controller.evaluate(
                                SessionBridge.tapKey(
                                    key: key,
                                    code: code,
                                    ctrl: modifiers.ctrl,
                                    alt: modifiers.alt,
                                    meta: modifiers.meta,
                                    shift: modifiers.shift
                                )
                            )
                        },
                        onCAD: { controller.evaluate(SessionBridge.cad) },
                        onPaste: onPaste
                    )
                }
                .padding(10)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private func toggleButton(_ title: String, systemImage: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .tint(isOn ? Color.accentColor : Color.gray.opacity(0.45))
    }
}
