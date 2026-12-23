import Foundation
import CoreGraphics

struct DisplayBounds: Equatable {
    var x: Int
    var y: Int
    var width: Int
    var height: Int

    var cgSize: CGSize { CGSize(width: width, height: height) }

    var maxX: Int { x + width }
    var maxY: Int { y + height }

    func contains(x tileX: Int, y tileY: Int) -> Bool {
        tileX >= x && tileY >= y && tileX < maxX && tileY < maxY
    }
}

struct RemoteDisplay: Equatable, Identifiable {
    var index: Int
    var logicalBounds: DisplayBounds
    var physicalWidth: Int
    var physicalHeight: Int

    var id: Int { index }

    var scaleFactor: CGFloat {
        guard logicalBounds.width > 0 else { return 1 }
        return CGFloat(physicalWidth) / CGFloat(logicalBounds.width)
    }

    var title: String {
        if index < 0 {
            return "All Monitors (\(logicalBounds.width)×\(logicalBounds.height))"
        }
        return "Monitor \(index + 1) (\(logicalBounds.width)×\(logicalBounds.height))"
    }

    var shortTitle: String {
        index < 0 ? "All" : "Monitor \(index + 1)"
    }
}

enum MonitorChoice: Equatable, Hashable {
    case display(Int)
    case all

    var storageKey: String {
        switch self {
        case .display(let index): return "display-\(index)"
        case .all: return "all"
        }
    }

    var pillTitle: String {
        switch self {
        case .display(let index): return "Monitor \(index + 1)"
        case .all: return "All"
        }
    }

    static func parse(_ key: String) -> MonitorChoice? {
        if key == "all" { return .all }
        if key.hasPrefix("display-"), let index = Int(key.dropFirst("display-".count)), index >= 0 {
            return .display(index)
        }
        return nil
    }
}

struct CanvasViewport: Equatable {
    var zoomScale: CGFloat
    var offsetX: CGFloat
    var offsetY: CGFloat
    var fitMode: Bool

    static let fit = CanvasViewport(zoomScale: 0, offsetX: 0, offsetY: 0, fitMode: true)
}

final class MonitorViewportMemory {
    private var states: [String: CanvasViewport] = [:]

    func save(_ choice: MonitorChoice, viewport: CanvasViewport) {
        states[choice.storageKey] = viewport
    }

    func restore(_ choice: MonitorChoice) -> CanvasViewport? {
        states[choice.storageKey]
    }

    func reset() {
        states.removeAll()
    }

    var storedKeys: [String] {
        states.keys.sorted()
    }
}

enum TileCoordinateSpace: String, Equatable {
    case absolute
    case local
}

enum CanvasViewportPolicy {
    static func shouldResetViewport(previousSize: CGSize, nextSize: CGSize, monitorChanged: Bool, userRequestedFit: Bool) -> Bool {
        monitorChanged || userRequestedFit || (previousSize != .zero && previousSize != nextSize)
    }

    static func shouldRefitAfterLayout(containerSizeChanged: Bool, fitMode: Bool) -> Bool {
        containerSizeChanged && fitMode
    }
}

enum SessionChromeIsolation {
    static func menuRebuildsOnTelemetryTick() -> Bool { false }
}

enum DisplayGeometry {
    static let allMonitorsIndex = -1

    static func parse(_ payload: JSONValue) -> [RemoteDisplay] {
        displayEntries(in: payload).enumerated().compactMap { index, item in
            parseDisplay(item, index: index)
        }
    }

    static func diagnosticNote(for payload: JSONValue, displays: [RemoteDisplay]) -> String {
        let summary = displays.map { display in
            let bounds = display.logicalBounds
            return "id=\(display.index) name=\(display.title) origin=\(bounds.x),\(bounds.y) bounds=\(bounds.width)x\(bounds.height) scale=\(String(format: "%.2f", display.scaleFactor)) physical=\(display.physicalWidth)x\(display.physicalHeight)"
        }.joined(separator: "; ")
        if displays.count <= 1 {
            let keys = payload.object?.keys.sorted().joined(separator: ",") ?? ""
            return "SCREEN_SIZE_PACKET displays=\(displays.count) \(summary) keys=\(keys)"
        }
        return "SCREEN_SIZE_PACKET displays=\(displays.count) \(summary)"
    }

    private static func displayEntries(in payload: JSONValue) -> [JSONValue] {
        for key in ["dimensions", "displays", "screens", "monitors"] {
            if let array = payload[key].array, !array.isEmpty {
                return array
            }
        }
        return []
    }

    private static func parseDisplay(_ item: JSONValue, index: Int) -> RemoteDisplay? {
        let bounds = firstObject(item, keys: ["logicalBounds", "bounds", "rect"]) ?? item
        let width = bounds["width"].int ?? bounds["w"].int ?? 0
        let height = bounds["height"].int ?? bounds["h"].int ?? 0
        guard width > 0, height > 0 else { return nil }
        let scale = number(item["scaleFactor"]) ?? number(item["scale"]) ?? number(item["dpi"]).map { $0 > 10 ? $0 / 96 : $0 }
        let physical = firstObject(item, keys: ["physicalSize", "physical"])
        let physicalWidth = physical?["width"].int ?? scale.map { Int((Double(width) * $0).rounded()) } ?? width
        let physicalHeight = physical?["height"].int ?? scale.map { Int((Double(height) * $0).rounded()) } ?? height
        return RemoteDisplay(
            index: index,
            logicalBounds: DisplayBounds(
                x: bounds["x"].int ?? 0,
                y: bounds["y"].int ?? 0,
                width: width,
                height: height
            ),
            physicalWidth: physicalWidth,
            physicalHeight: physicalHeight
        )
    }

    private static func number(_ value: JSONValue) -> Double? {
        if let int = value.int { return Double(int) }
        if let string = value.string { return Double(string) }
        return nil
    }

    private static func firstObject(_ item: JSONValue, keys: [String]) -> JSONValue? {
        for key in keys where item[key].object != nil {
            return item[key]
        }
        return nil
    }

    static func unionBounds(of displays: [RemoteDisplay]) -> DisplayBounds? {
        guard let first = displays.first else { return nil }
        var minX = first.logicalBounds.x
        var minY = first.logicalBounds.y
        var maxX = first.logicalBounds.maxX
        var maxY = first.logicalBounds.maxY
        for display in displays.dropFirst() {
            minX = min(minX, display.logicalBounds.x)
            minY = min(minY, display.logicalBounds.y)
            maxX = max(maxX, display.logicalBounds.maxX)
            maxY = max(maxY, display.logicalBounds.maxY)
        }
        return DisplayBounds(x: minX, y: minY, width: max(maxX - minX, 1), height: max(maxY - minY, 1))
    }

    static func allMonitorsDisplay(from displays: [RemoteDisplay]) -> RemoteDisplay? {
        guard displays.count > 1, let bounds = unionBounds(of: displays) else { return displays.first }
        let scale = displays.map(\.scaleFactor).max() ?? 1
        return RemoteDisplay(
            index: allMonitorsIndex,
            logicalBounds: bounds,
            physicalWidth: Int((CGFloat(bounds.width) * scale).rounded()),
            physicalHeight: Int((CGFloat(bounds.height) * scale).rounded())
        )
    }

    static func display(for choice: MonitorChoice, in displays: [RemoteDisplay]) -> RemoteDisplay? {
        switch choice {
        case .all:
            return allMonitorsDisplay(from: displays) ?? displays.first
        case .display(let index):
            if displays.indices.contains(index) { return displays[index] }
            return displays.first
        }
    }

    static func retainedChoice(_ choice: MonitorChoice, displays: [RemoteDisplay]) -> MonitorChoice {
        _ = displays
        return choice
    }

    static func canvasOrigin(tileX: Int, tileY: Int, tileWidth: Int, tileHeight: Int, display: RemoteDisplay) -> (x: Int, y: Int)? {
        canvasPlacement(tileX: tileX, tileY: tileY, tileWidth: tileWidth, tileHeight: tileHeight, display: display).map { ($0.x, $0.y) }
    }

    static func canvasPlacement(
        tileX: Int,
        tileY: Int,
        tileWidth: Int,
        tileHeight: Int,
        display: RemoteDisplay
    ) -> (x: Int, y: Int, space: TileCoordinateSpace)? {
        let bounds = display.logicalBounds
        let width = max(tileWidth, 1)
        let height = max(tileHeight, 1)
        let absoluteX = tileX - bounds.x
        let absoluteY = tileY - bounds.y
        let absoluteFits = absoluteX < bounds.width && absoluteY < bounds.height && absoluteX + width > 0 && absoluteY + height > 0
        let localFits = tileX < bounds.width && tileY < bounds.height && tileX + width > 0 && tileY + height > 0
        let absoluteInside = tileX < bounds.maxX && tileX + width > bounds.x && tileY < bounds.maxY && tileY + height > bounds.y
        if absoluteInside && absoluteFits {
            return (absoluteX, absoluteY, .absolute)
        }
        if localFits {
            return (tileX, tileY, .local)
        }
        if absoluteFits {
            return (absoluteX, absoluteY, .absolute)
        }
        return nil
    }

    static func resolvedChoice(_ choice: MonitorChoice, displays: [RemoteDisplay]) -> MonitorChoice {
        guard !displays.isEmpty else { return .display(0) }
        switch choice {
        case .all:
            return displays.count > 1 ? .all : .display(0)
        case .display(let index):
            return displays.indices.contains(index) ? .display(index) : .display(0)
        }
    }

    static func scaleFactor(forTileX x: Int, y: Int, displays: [RemoteDisplay], fallback: RemoteDisplay) -> CGFloat {
        if let match = displays.first(where: { $0.logicalBounds.contains(x: x, y: y) }) {
            return max(match.scaleFactor, 0.01)
        }
        return max(fallback.scaleFactor, 0.01)
    }

    static func monitorSwitchPayloads(for display: RemoteDisplay, quality: SessionQuality) -> [[String: Any]] {
        [
            grabPayload(for: display, quality: quality),
            ["type": SHMsg.screenContinuous, "continuousSend": true],
            ["type": SHMsg.screenForceResendAll]
        ]
    }

    static func tileIntersects(_ tileX: Int, y tileY: Int, width: Int, height: Int, display: RemoteDisplay) -> Bool {
        let tile = DisplayBounds(x: tileX, y: tileY, width: max(width, 1), height: max(height, 1))
        let bounds = display.logicalBounds
        return tile.x < bounds.maxX && tile.maxX > bounds.x && tile.y < bounds.maxY && tile.maxY > bounds.y
    }

    static func grabPayload(for display: RemoteDisplay, quality: SessionQuality) -> [String: Any] {
        [
            "type": SHMsg.screenGrab,
            "grabArea": [
                "x": display.logicalBounds.x,
                "y": display.logicalBounds.y,
                "width": display.logicalBounds.width,
                "height": display.logicalBounds.height
            ],
            "enc": quality.encoding,
            "fil": quality.filter,
            "comp": quality.compression,
            "coldepth": quality.colorDepth,
            "suggested_delay": quality.suggestedDelay
        ]
    }
}

enum KeyboardAutoPan {
    static func adjustedOffset(
        current: CGPoint,
        cursorInView: CGPoint,
        viewportHeight: CGFloat,
        keyboardOverlap: CGFloat,
        padding: CGFloat = 28
    ) -> CGPoint {
        guard keyboardOverlap > 1, viewportHeight > 1 else { return current }
        let visibleBottom = viewportHeight - keyboardOverlap - padding
        guard cursorInView.y > visibleBottom else { return current }
        let delta = cursorInView.y - visibleBottom
        return CGPoint(x: current.x, y: current.y + delta)
    }
}
