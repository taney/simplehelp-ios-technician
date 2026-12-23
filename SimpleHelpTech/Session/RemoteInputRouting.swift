import Foundation

enum RemoteInputSource: Equatable {
    case directFinger
    case twoFingerTap
    case indirectPointer(secondary: Bool)
}

struct RemoteClickDecision: Equatable {
    var button: Int
    var native: Int

    var isRightClick: Bool {
        button == SHMsg.buttonRight && native == 2
    }
}

enum RemoteInputRouter {
    static func shouldSendRemoteInput(viewOnly: Bool) -> Bool {
        ViewOnlyPolicy.allowsRemoteInput(viewOnly: viewOnly)
    }

    static func click(for source: RemoteInputSource) -> RemoteClickDecision {
        switch source {
        case .directFinger:
            return RemoteClickDecision(button: SHMsg.buttonLeft, native: 0)
        case .twoFingerTap:
            return RemoteClickDecision(button: SHMsg.buttonRight, native: 2)
        case .indirectPointer(let secondary):
            return secondary
                ? RemoteClickDecision(button: SHMsg.buttonRight, native: 2)
                : RemoteClickDecision(button: SHMsg.buttonLeft, native: 0)
        }
    }

    /// Finger taps must ignore leftover pointer hover or secondary-button state.
    static func fingerClick(
        pointerHovering: Bool,
        lastPointerNative: Int
    ) -> RemoteClickDecision {
        _ = pointerHovering
        _ = lastPointerNative
        return click(for: .directFinger)
    }

    static func contextMenuWouldSendRightClick(
        attached: Bool,
        pointerHovering: Bool,
        lastPointerNative: Int,
        directFingerTap: Bool
    ) -> Bool {
        guard attached, directFingerTap else { return false }
        return pointerHovering || lastPointerNative == 2
    }
}

enum MouseClickSequence {
    static func payloads(x: Int, y: Int, button: Int, native: Int) -> [[String: Any]] {
        [
            SessionMessages.mouseMove(x: x, y: y),
            SessionMessages.mouseButton(down: true, button: button, native: native, x: x, y: y),
            SessionMessages.mouseButton(down: false, button: button, native: native, x: x, y: y)
        ]
    }

    static func isOrderedClick(_ payloads: [[String: Any]], button: Int, native: Int) -> Bool {
        guard payloads.count == 3 else { return false }
        let move = payloads[0]
        let down = payloads[1]
        let up = payloads[2]
        return move["type"] as? Int == SHMsg.mouseMove
            && down["type"] as? Int == SHMsg.mouseDown
            && up["type"] as? Int == SHMsg.mouseUp
            && down["button"] as? Int == button
            && up["button"] as? Int == button
            && down["nativebutton"] as? Int == native
            && up["nativebutton"] as? Int == native
    }
}

@MainActor
final class MouseSendSerializer {
    private var tail: Task<Void, Never>?
    private(set) var completed = 0

    func enqueue(_ operation: @escaping @MainActor () async -> Void) {
        let previous = tail
        tail = Task { @MainActor in
            await previous?.value
            await operation()
            self.completed += 1
        }
    }

    func waitUntilIdle() async {
        await tail?.value
    }
}
