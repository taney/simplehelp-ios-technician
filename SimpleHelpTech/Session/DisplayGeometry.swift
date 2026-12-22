import Foundation
import CoreGraphics

struct DisplayBounds: Equatable {
    var x: Int
    var y: Int
    var width: Int
    var height: Int

    var cgSize: CGSize { CGSize(width: width, height: height) }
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
        "Display \(index + 1) (\(logicalBounds.width)×\(logicalBounds.height))"
    }
}

enum DisplayGeometry {
    static func parse(_ payload: JSONValue) -> [RemoteDisplay] {
        (payload["dimensions"].array ?? []).enumerated().compactMap { index, item in
            let bounds = item["logicalBounds"]
            let physical = item["physicalSize"]
            let width = bounds["width"].int ?? 0
            let height = bounds["height"].int ?? 0
            guard width > 0, height > 0 else { return nil }
            return RemoteDisplay(
                index: index,
                logicalBounds: DisplayBounds(
                    x: bounds["x"].int ?? 0,
                    y: bounds["y"].int ?? 0,
                    width: width,
                    height: height
                ),
                physicalWidth: physical["width"].int ?? width,
                physicalHeight: physical["height"].int ?? height
            )
        }
    }
}
