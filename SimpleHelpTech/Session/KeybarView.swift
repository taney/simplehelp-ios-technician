import SwiftUI

struct StickyModifiers: Equatable {
    var ctrl = false
    var alt = false
    var meta = false
    var shift = false
}

struct KeybarView: View {
    @Binding var modifiers: StickyModifiers
    var onKey: (String, String) -> Void
    var onCAD: () -> Void
    var onPaste: () -> Void

    private let arrows: [(String, String, String)] = [
        ("←", "ArrowLeft", "ArrowLeft"),
        ("↑", "ArrowUp", "ArrowUp"),
        ("↓", "ArrowDown", "ArrowDown"),
        ("→", "ArrowRight", "ArrowRight")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    keyButton("Esc") { onKey("Escape", "Escape") }
                    keyButton("Tab") { onKey("Tab", "Tab") }
                    modifierButton("Ctrl", isOn: modifiers.ctrl) { modifiers.ctrl.toggle() }
                    modifierButton("Alt", isOn: modifiers.alt) { modifiers.alt.toggle() }
                    modifierButton("Cmd/Win", isOn: modifiers.meta) { modifiers.meta.toggle() }
                    modifierButton("Shift", isOn: modifiers.shift) { modifiers.shift.toggle() }
                    keyButton("Ctrl+Alt+Del", action: onCAD)
                    keyButton("Paste", action: onPaste)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(arrows, id: \.1) { item in
                        keyButton(item.0) { onKey(item.1, item.2) }
                    }
                    ForEach(1...12, id: \.self) { index in
                        keyButton("F\(index)") { onKey("F\(index)", "F\(index)") }
                    }
                }
            }
        }
        .padding(10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func keyButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.bordered)
            .controlSize(.small)
    }

    private func modifierButton(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.borderedProminent)
            .tint(isOn ? Color.accentColor : Color.gray.opacity(0.45))
            .controlSize(.small)
    }
}
