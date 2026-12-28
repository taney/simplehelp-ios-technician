import Foundation

enum RemoteOSKind: String {
    case windows
    case mac
    case other

    static func detect(_ raw: String) -> RemoteOSKind {
        let value = raw.lowercased()
        if value.contains("mac") || value.contains("os x") || value.contains("darwin") {
            return .mac
        }
        if value.contains("linux") || value.contains("unix") || value.contains("ubuntu") || value.contains("debian") {
            return .other
        }
        if value.contains("win") {
            return .windows
        }
        return .windows
    }

    var superKeyCode: Int {
        self == .mac ? JavaKeyMapper.meta : JavaKeyMapper.windows
    }

    var superKeyLabel: String {
        self == .mac ? "Cmd" : "Win"
    }

    var terminalShell: Int {
        self == .windows ? 1 : 3
    }
}

enum SessionMessages {
    static func mouseMove(x: Int, y: Int) -> [String: Any] {
        ["type": SHMsg.mouseMove, "point": ["x": x, "y": y]]
    }

    static func mouseButton(down: Bool, button: Int, native: Int, x: Int, y: Int) -> [String: Any] {
        [
            "type": down ? SHMsg.mouseDown : SHMsg.mouseUp,
            "point": ["x": x, "y": y],
            "button": button,
            "nativebutton": native
        ]
    }

    static func mouseWheel(_ amount: Int) -> [String: Any] {
        ["type": SHMsg.mouseWheel, "amount": amount]
    }

    static func terminalNew(shell: Int) -> [String: Any] {
        ["type": SHMsg.terminalNew, "terminalNumber": 0, "shell": shell]
    }

    static func terminalWinSize(rows: Int, cols: Int) -> [String: Any] {
        ["type": SHMsg.terminalWinSize, "terminalNumber": 0, "rows": rows, "cols": cols]
    }

    static func terminalCommand(_ data: String) -> [String: Any] {
        ["type": SHMsg.terminalCommand, "terminalNumber": 0, "dataString": data]
    }

    static func cad(conv: String) -> [String: Any] {
        [
            "type": SHMsg.asyncCommand,
            "conv": conv,
            "command": [
                "type": SHMsg.requestElevationAndRun,
                "command": ["type": SHMsg.commandDoControlAltDelete]
            ]
        ]
    }

    static func asyncCommand(conv: String, command: [String: Any]) -> [String: Any] {
        ["type": SHMsg.asyncCommand, "conv": conv, "command": command]
    }
}

enum ElevationAndRun {
    static func followUpCommand(from response: JSONValue) -> [String: Any]? {
        guard response["type"].int == SHMsg.requestElevationAndRun else { return nil }
        guard let object = response["command"].object else { return nil }
        return object.mapValues { $0.foundationObject() }
    }

    static func isElevationRequired(_ response: JSONValue) -> Bool {
        response["type"].int == SHMsg.errorElevationRequired
    }

    static func isError(_ response: JSONValue) -> Bool {
        response["type"].int == SHMsg.error
    }
}

enum MouseMapping {
    static func clampLocal(x: Int, y: Int, width: Int, height: Int) -> (x: Int, y: Int) {
        let maxX = max(width - 1, 0)
        let maxY = max(height - 1, 0)
        return (min(max(x, 0), maxX), min(max(y, 0), maxY))
    }

    static func absolute(localX: Int, localY: Int, originX: Int, originY: Int) -> (x: Int, y: Int) {
        (localX + originX, localY + originY)
    }

    static func canvasPoint(inImage point: CGPoint, displaySize: CGSize) -> CGPoint? {
        guard displaySize.width > 1, displaySize.height > 1 else { return nil }
        guard point.x.isFinite, point.y.isFinite else { return nil }
        let clamped = clampLocal(
            x: Int(point.x.rounded()),
            y: Int(point.y.rounded()),
            width: Int(displaySize.width),
            height: Int(displaySize.height)
        )
        return CGPoint(x: clamped.x, y: clamped.y)
    }
}

enum SessionLayoutMode: String, Equatable {
    case desktop
    case terminal
    case split
}

enum SessionHUDLayout {
    static let telemetryPillWidth: CGFloat = 132
    static let statusPillMaxWidth: CGFloat = 168
    static let expandedMenuWidth: CGFloat = 92
    static let compactMenuWidth: CGFloat = 44
    static let menuTitleMinimumWidth: CGFloat = 600

    static func showsMenuTitle(containerWidth: CGFloat, regularSizeClass: Bool) -> Bool {
        regularSizeClass || containerWidth >= menuTitleMinimumWidth
    }

    static func toolbarMaxWidth(containerWidth: CGFloat, showsMenuTitle: Bool) -> CGFloat {
        let menuWidth = showsMenuTitle ? expandedMenuWidth : compactMenuWidth
        return max(containerWidth - menuWidth - 28, 160)
    }

    static func telemetryText(latencyMs: Int, framesPerSecond: Double) -> String {
        "\(latencyText(latencyMs: latencyMs)) · \(frameRateText(framesPerSecond: framesPerSecond))"
    }

    static func latencyText(latencyMs: Int) -> String {
        latencyMs > 0 ? String(format: "%4d ms", min(latencyMs, 9999)) : "   — ms"
    }

    static func frameRateText(framesPerSecond: Double) -> String {
        framesPerSecond > 0 ? String(format: "%2.0f fps", min(framesPerSecond, 99)) : " — fps"
    }

    /// Green under 100 ms, yellow from 100 through 250 ms, red above 250 ms.
    static func latencyGrade(latencyMs: Int) -> SessionTelemetryGrade {
        guard latencyMs > 0 else { return .unmeasured }
        if latencyMs < 100 { return .good }
        if latencyMs <= 250 { return .fair }
        return .poor
    }

    /// Green at 8 fps or higher, yellow from 3 through 7 fps, red at 2 fps or lower.
    /// Zero, or an idle gap with no input, stays neutral.
    static func frameRateGrade(framesPerSecond: Double, idle: Bool = false) -> SessionTelemetryGrade {
        guard !idle, framesPerSecond > 0 else { return .unmeasured }
        if framesPerSecond >= 8 { return .good }
        if framesPerSecond > 2 { return .fair }
        return .poor
    }
}

enum SessionTelemetryGrade: String, Equatable {
    case good
    case fair
    case poor
    case unmeasured
}

enum SessionChrome {
    static let expandedToolbarHeight: CGFloat = 168
    static let collapsedHandleSize = CGSize(width: 52, height: 36)
    static let collapsedMenuSize = CGSize(width: 92, height: 36)

    static func exclusionRect(in size: CGSize, expanded: Bool) -> CGRect {
        exclusionRects(in: size, expanded: expanded).first ?? .zero
    }

    static func exclusionRects(in size: CGSize, expanded: Bool) -> [CGRect] {
        if expanded {
            return [CGRect(x: 0, y: 0, width: size.width, height: min(expandedToolbarHeight, size.height))]
        }
        let menu = collapsedMenuSize
        let handle = collapsedHandleSize
        return [
            CGRect(x: 8, y: 8, width: menu.width, height: menu.height),
            CGRect(
                x: max(size.width - handle.width - 12, 0),
                y: 8,
                width: handle.width,
                height: handle.height
            )
        ]
    }

    static func excludes(_ point: CGPoint, in size: CGSize, expanded: Bool) -> Bool {
        exclusionRects(in: size, expanded: expanded).contains { $0.contains(point) }
    }

    static func pointerHotspotOrigin(for tip: CGPoint) -> CGPoint {
        tip
    }

    static func clampSplitRatio(_ ratio: CGFloat) -> CGFloat {
        min(max(ratio, 0.28), 0.78)
    }

    static func splitWidths(total: CGFloat, ratio: CGFloat, divider: CGFloat = 10) -> (desktop: CGFloat, terminal: CGFloat) {
        let usable = max(total - divider, 1)
        let desktop = usable * clampSplitRatio(ratio)
        return (desktop, max(usable - desktop, 1))
    }
}
