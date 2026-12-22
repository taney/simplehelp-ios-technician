import SwiftUI
import UIKit

struct KeyboardCaptureView: UIViewRepresentable {
    @ObservedObject var session: SessionClient
    @Binding var modifiers: StickyModifiers
    var terminalMode: Bool

    func makeUIView(context: Context) -> KeyboardResponderView {
        let view = KeyboardResponderView()
        view.session = session
        view.terminalMode = terminalMode
        view.onModifierClear = { context.coordinator.clearLatched() }
        context.coordinator.modifiers = modifiers
        return view
    }

    func updateUIView(_ uiView: KeyboardResponderView, context: Context) {
        uiView.session = session
        uiView.terminalMode = terminalMode
        uiView.modifierMask = modifiers.mask
        context.coordinator.modifiers = modifiers
        context.coordinator.binding = $modifiers
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var modifiers = StickyModifiers()
        var binding: Binding<StickyModifiers>?
        func clearLatched() {
            binding?.wrappedValue = StickyModifiers()
        }
    }
}

struct StickyModifiers: Equatable {
    var ctrl = false
    var alt = false
    var meta = false
    var shift = false

    var mask: Int {
        var value = 0
        if shift { value |= SHModifier.shift }
        if ctrl { value |= SHModifier.ctrl }
        if meta { value |= SHModifier.meta }
        if alt { value |= SHModifier.alt }
        return value
    }
}

final class KeyboardResponderView: UIView, UIKeyInput {
    weak var session: SessionClient?
    var terminalMode = false
    var modifierMask = 0
    var onModifierClear: (() -> Void)?

    override var canBecomeFirstResponder: Bool { true }
    var hasText: Bool { true }
    var keyboardType: UIKeyboardType = .asciiCapable
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none

    func insertText(_ text: String) {
        guard let session else { return }
        if terminalMode {
            session.sendTerminal(text == "\n" ? "\r" : text)
            return
        }
        if modifierMask != 0, text.count == 1, let character = text.first, let vk = JavaKeyMapper.vk(forCharacter: character) {
            session.sendMappedKey(vk, pressed: true, modifier: modifierMask, andRelease: true)
            onModifierClear?()
            return
        }
        session.sendUnicode(text, modifier: modifierMask)
        if modifierMask != 0 { onModifierClear?() }
    }

    func deleteBackward() {
        if terminalMode {
            session?.sendTerminal("\u{7F}")
        } else {
            session?.sendMappedKey(JavaKeyMapper.backspace, pressed: true, modifier: modifierMask, andRelease: true)
        }
    }
}
