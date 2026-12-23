import Foundation

enum SessionToolbarItem: String, CaseIterable, Identifiable, Codable {
    case inputMode
    case keyboard
    case shortcuts
    case monitor
    case quality
    case cad
    case clipboard
    case files
    case fit
    case oneToOne
    case terminal
    case split
    case viewOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .inputMode: return "Trackpad / Touch"
        case .keyboard: return "Keyboard"
        case .shortcuts: return "Shortcuts"
        case .monitor: return "Monitor"
        case .quality: return "Quality"
        case .cad: return "CAD"
        case .clipboard: return "Clipboard"
        case .files: return "Files"
        case .fit: return "Fit / Zoom"
        case .oneToOne: return "1:1"
        case .terminal: return "Terminal"
        case .split: return "Split"
        case .viewOnly: return "View-Only"
        }
    }

    static let defaultOrder: [SessionToolbarItem] = [
        .viewOnly, .inputMode, .keyboard, .shortcuts, .monitor, .quality, .cad,
        .clipboard, .files, .fit, .oneToOne, .terminal, .split
    ]
}

struct SessionToolbarPreferences: Equatable {
    var order: [SessionToolbarItem]
    var hidden: Set<SessionToolbarItem>

    static let `default` = SessionToolbarPreferences(
        order: SessionToolbarItem.defaultOrder,
        hidden: []
    )

    var visibleItems: [SessionToolbarItem] {
        order.filter { !hidden.contains($0) }
    }

    mutating func toggleHidden(_ item: SessionToolbarItem) {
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
        var seen = Set<SessionToolbarItem>()
        var next: [SessionToolbarItem] = []
        for item in order where seen.insert(item).inserted {
            next.append(item)
        }
        for item in SessionToolbarItem.defaultOrder where seen.insert(item).inserted {
            next.append(item)
        }
        order = next
        hidden = hidden.intersection(Set(SessionToolbarItem.allCases))
    }
}

enum SessionToolbarStore {
    static let orderKey = "session.topToolbar.order"
    static let hiddenKey = "session.topToolbar.hidden"

    static func load(from defaults: UserDefaults = .standard) -> SessionToolbarPreferences {
        var prefs = SessionToolbarPreferences.default
        let savedOrder = defaults.array(forKey: orderKey) as? [String]
        if let savedOrder {
            prefs.order = savedOrder.compactMap(SessionToolbarItem.init(rawValue:))
        }
        if let raw = defaults.array(forKey: hiddenKey) as? [String] {
            prefs.hidden = Set(raw.compactMap(SessionToolbarItem.init(rawValue:)))
        }
        prefs.normalize()
        if let savedOrder, !savedOrder.contains(SessionToolbarItem.monitor.rawValue) {
            prefs.hidden.remove(.monitor)
        }
        if let savedOrder, !savedOrder.contains(SessionToolbarItem.viewOnly.rawValue) {
            prefs.hidden.remove(.viewOnly)
        }
        return prefs
    }

    static func save(_ prefs: SessionToolbarPreferences, to defaults: UserDefaults = .standard) {
        var normalized = prefs
        normalized.normalize()
        defaults.set(normalized.order.map(\.rawValue), forKey: orderKey)
        defaults.set(normalized.hidden.map(\.rawValue).sorted(), forKey: hiddenKey)
    }
}
