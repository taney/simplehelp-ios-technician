import Foundation

enum ShortcutItem: String, CaseIterable, Identifiable, Codable {
    case escape
    case tab
    case win
    case ctrl
    case alt
    case altTab
    case taskManager
    case winR
    case winX
    case copy
    case paste
    case f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12
    case left, up, down, right
    case cad

    var id: String { rawValue }

    var title: String {
        switch self {
        case .escape: return "Esc"
        case .tab: return "Tab"
        case .win: return "Win"
        case .ctrl: return "Ctrl"
        case .alt: return "Alt"
        case .altTab: return "Alt+Tab"
        case .taskManager: return "Ctrl+Shift+Esc"
        case .winR: return "Win+R"
        case .winX: return "Win+X"
        case .copy: return "Copy"
        case .paste: return "Paste"
        case .f1: return "F1"
        case .f2: return "F2"
        case .f3: return "F3"
        case .f4: return "F4"
        case .f5: return "F5"
        case .f6: return "F6"
        case .f7: return "F7"
        case .f8: return "F8"
        case .f9: return "F9"
        case .f10: return "F10"
        case .f11: return "F11"
        case .f12: return "F12"
        case .left: return "←"
        case .up: return "↑"
        case .down: return "↓"
        case .right: return "→"
        case .cad: return "CAD"
        }
    }

    var isModifier: Bool {
        self == .ctrl || self == .alt || self == .win
    }

    static let defaultOrder: [ShortcutItem] = [
        .escape, .tab, .win, .ctrl, .alt, .altTab, .taskManager, .winR, .winX, .copy, .paste,
        .f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12,
        .left, .up, .down, .right, .cad
    ]

    static func functionKey(_ item: ShortcutItem) -> Int? {
        switch item {
        case .f1: return 112
        case .f2: return 113
        case .f3: return 114
        case .f4: return 115
        case .f5: return 116
        case .f6: return 117
        case .f7: return 118
        case .f8: return 119
        case .f9: return 120
        case .f10: return 121
        case .f11: return 122
        case .f12: return 123
        default: return nil
        }
    }
}

struct ShortcutBarPreferences: Equatable {
    var order: [ShortcutItem]
    var hidden: Set<ShortcutItem>
    var collapsed: Bool
    var visibleFromHUD: Bool

    static let `default` = ShortcutBarPreferences(
        order: ShortcutItem.defaultOrder,
        hidden: [],
        collapsed: false,
        visibleFromHUD: true
    )

    var visibleItems: [ShortcutItem] {
        order.filter { !hidden.contains($0) }
    }

    mutating func toggleHidden(_ item: ShortcutItem) {
        if hidden.contains(item) {
            hidden.remove(item)
        } else {
            hidden.insert(item)
        }
    }

    mutating func move(from source: IndexSet, to destination: Int) {
        let moving = source.sorted().map { order[$0] }
        for index in source.sorted(by: >) {
            order.remove(at: index)
        }
        let insertion = destination - source.filter { $0 < destination }.count
        order.insert(contentsOf: moving, at: max(0, min(insertion, order.count)))
    }

    mutating func normalize() {
        var seen = Set<ShortcutItem>()
        var next: [ShortcutItem] = []
        for item in order where seen.insert(item).inserted {
            next.append(item)
        }
        for item in ShortcutItem.defaultOrder where seen.insert(item).inserted {
            next.append(item)
        }
        order = next
        hidden = hidden.intersection(Set(ShortcutItem.allCases))
    }
}

enum ShortcutBarStore {
    static let orderKey = "session.shortcutBar.order"
    static let hiddenKey = "session.shortcutBar.hidden"
    static let collapsedKey = "session.shortcutBar.collapsed"
    static let hudVisibleKey = "session.shortcutBar.hudVisible"

    static func load(from defaults: UserDefaults = .standard) -> ShortcutBarPreferences {
        var prefs = ShortcutBarPreferences.default
        if let raw = defaults.array(forKey: orderKey) as? [String] {
            prefs.order = raw.compactMap(ShortcutItem.init(rawValue:))
        }
        if let raw = defaults.array(forKey: hiddenKey) as? [String] {
            prefs.hidden = Set(raw.compactMap(ShortcutItem.init(rawValue:)))
        }
        if defaults.object(forKey: collapsedKey) != nil {
            prefs.collapsed = defaults.bool(forKey: collapsedKey)
        }
        if defaults.object(forKey: hudVisibleKey) != nil {
            prefs.visibleFromHUD = defaults.bool(forKey: hudVisibleKey)
        }
        prefs.normalize()
        return prefs
    }

    static func save(_ prefs: ShortcutBarPreferences, to defaults: UserDefaults = .standard) {
        var normalized = prefs
        normalized.normalize()
        defaults.set(normalized.order.map(\.rawValue), forKey: orderKey)
        defaults.set(normalized.hidden.map(\.rawValue).sorted(), forKey: hiddenKey)
        defaults.set(normalized.collapsed, forKey: collapsedKey)
        defaults.set(normalized.visibleFromHUD, forKey: hudVisibleKey)
    }
}

enum ShortcutChord {
    static func copyModifier(os: RemoteOSKind) -> Int {
        os == .mac ? SHModifier.meta : SHModifier.ctrl
    }

    static func letterVK(_ character: Character) -> Int {
        JavaKeyMapper.vk(forCharacter: character) ?? 0
    }
}
