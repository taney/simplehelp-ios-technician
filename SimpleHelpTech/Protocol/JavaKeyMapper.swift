import Foundation

enum JavaKeyMapper {
    static let enter = 10
    static let backspace = 8
    static let tab = 9
    static let shift = 16
    static let control = 17
    static let alt = 18
    static let escape = 27
    static let space = 32
    static let pageUp = 33
    static let pageDown = 34
    static let end = 35
    static let home = 36
    static let left = 37
    static let up = 38
    static let right = 39
    static let down = 40
    static let delete = 127
    static let meta = 157
    static let windows = 524

    static func vk(forSpecial key: String) -> Int? {
        switch key {
        case "Enter", "Return": return enter
        case "Backspace": return backspace
        case "Tab": return tab
        case "Shift": return shift
        case "Control", "Ctrl": return control
        case "Alt": return alt
        case "Escape", "Esc": return escape
        case " ": return space
        case "PageUp": return pageUp
        case "PageDown": return pageDown
        case "End": return end
        case "Home": return home
        case "ArrowLeft", "Left": return left
        case "ArrowUp", "Up": return up
        case "ArrowRight", "Right": return right
        case "ArrowDown", "Down": return down
        case "Delete": return delete
        case "Meta", "Cmd", "Command": return meta
        case "Win", "Windows": return windows
        default:
            if key.hasPrefix("F"), let number = Int(key.dropFirst()), (1...24).contains(number) {
                return number <= 12 ? 111 + number : 61440 + (number - 13)
            }
            return nil
        }
    }

    static func superKeyCode(osName: String) -> Int {
        RemoteOSKind.detect(osName).superKeyCode
    }

    static func superKeyLabel(osName: String) -> String {
        RemoteOSKind.detect(osName).superKeyLabel
    }

    static func vk(forCharacter character: Character) -> Int? {
        guard let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1 else {
            return nil
        }
        let value = Int(scalar.value)
        if (48...57).contains(value) { return value }
        if (65...90).contains(value) { return value }
        if (97...122).contains(value) { return value - 32 }
        switch character {
        case ",": return 44
        case "-": return 45
        case ".": return 46
        case "/": return 47
        case ";": return 59
        case "=": return 61
        case "[": return 91
        case "\\": return 92
        case "]": return 93
        case "`": return 192
        case "'": return 222
        default: return nil
        }
    }

    static func mappedKeyMessage(javaKeycode: Int, pressed: Bool, modifier: Int, andRelease: Bool = false) -> [String: Any] {
        [
            "type": SHMsg.key,
            "modifier": modifier,
            "keyPressed": pressed,
            "andRelease": andRelease,
            "preferMappedMode": false,
            "javaKeycode": javaKeycode,
            "nativeKeycode": -1,
            "characterTyped": SHMsg.charUndefined
        ]
    }

    static func unicodeKeyMessage(codePoint: Int, pressed: Bool, modifier: Int = 0, andRelease: Bool = false) -> [String: Any] {
        [
            "type": SHMsg.key,
            "modifier": modifier,
            "keyPressed": pressed,
            "andRelease": andRelease,
            "preferMappedMode": true,
            "javaKeycode": SHMsg.vkUndefined,
            "nativeKeycode": -1,
            "characterTyped": codePoint
        ]
    }
}
