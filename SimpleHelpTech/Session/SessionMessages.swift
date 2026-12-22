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
