import UIKit
import XCTest
@testable import SimpleHelpTech

final class StackedMonitorTests: XCTestCase {
    func testPositiveVerticalStackRendersEverySwitchAndMapsPointers() {
        assertStack(
            monitor1: DisplayBounds(x: 0, y: 0, width: 1920, height: 1080),
            monitor2: DisplayBounds(x: 0, y: 1080, width: 1920, height: 1080)
        )
    }

    func testNegativeVerticalStackRendersEverySwitchAndMapsPointers() {
        assertStack(
            monitor1: DisplayBounds(x: 0, y: 0, width: 1920, height: 1080),
            monitor2: DisplayBounds(x: 0, y: -1080, width: 1920, height: 1080)
        )
    }

    private func assertStack(monitor1: DisplayBounds, monitor2: DisplayBounds) {
        let displays = [
            RemoteDisplay(index: 0, logicalBounds: monitor1, physicalWidth: 1920, physicalHeight: 1080),
            RemoteDisplay(index: 1, logicalBounds: monitor2, physicalWidth: 1920, physicalHeight: 1080)
        ]
        XCTAssertEqual(DisplayGeometry.retainedChoice(.display(1), displays: displays), .display(1))
        XCTAssertEqual(DisplayGeometry.retainedChoice(.all, displays: displays), .all)
        XCTAssertEqual(DisplayGeometry.retainedChoice(.display(0), displays: displays), .display(0))

        let second = displays[1]
        let monitor2Canvas = Framebuffer()
        monitor2Canvas.resize(width: second.logicalBounds.width, height: second.logicalBounds.height, clear: true)
        XCTAssertTrue(monitor2Canvas.draw(tile: tile(x: second.logicalBounds.x, y: second.logicalBounds.y, color: .green), display: second))
        XCTAssertEqual(pixel(monitor2Canvas, x: 0, y: 0).green, 255)
        XCTAssertTrue(monitor2Canvas.draw(tile: tile(x: 0, y: 0, color: .blue), display: second))
        XCTAssertEqual(pixel(monitor2Canvas, x: 0, y: 0).blue, 255)

        let all = DisplayGeometry.allMonitorsDisplay(from: displays)!
        XCTAssertEqual(all.logicalBounds.width, 1920)
        XCTAssertEqual(all.logicalBounds.height, 2160)
        let union = Framebuffer()
        union.resize(width: all.logicalBounds.width, height: all.logicalBounds.height, clear: true)
        XCTAssertTrue(union.draw(tile: tile(x: monitor1.x, y: monitor1.y, color: .red), display: all))
        XCTAssertTrue(union.draw(tile: tile(x: monitor2.x, y: monitor2.y, color: .green), display: all))
        let monitor1LocalY = monitor1.y - all.logicalBounds.y
        let monitor2LocalY = monitor2.y - all.logicalBounds.y
        XCTAssertEqual(pixel(union, x: 0, y: monitor1LocalY).red, 255)
        XCTAssertEqual(pixel(union, x: 0, y: monitor2LocalY).green, 255)

        let first = displays[0]
        let monitor1Canvas = Framebuffer()
        monitor1Canvas.resize(width: first.logicalBounds.width, height: first.logicalBounds.height, clear: true)
        XCTAssertTrue(monitor1Canvas.draw(tile: tile(x: first.logicalBounds.x, y: first.logicalBounds.y, color: .red), display: first))
        XCTAssertEqual(pixel(monitor1Canvas, x: 0, y: 0).red, 255)

        assertPointer(localX: 40, localY: 80, display: first)
        assertPointer(localX: 40, localY: 80, display: second)
        assertPointer(localX: 40, localY: 1200, display: all)
    }

    private func assertPointer(localX: Int, localY: Int, display: RemoteDisplay) {
        let remote = MouseMapping.absolute(
            localX: localX,
            localY: localY,
            originX: display.logicalBounds.x,
            originY: display.logicalBounds.y
        )
        XCTAssertEqual(remote.x, localX + display.logicalBounds.x)
        XCTAssertEqual(remote.y, localY + display.logicalBounds.y)
        XCTAssertEqual(remote.x - display.logicalBounds.x, localX)
        XCTAssertEqual(remote.y - display.logicalBounds.y, localY)
    }

    private func tile(x: Int, y: Int, color: UIColor) -> ScreenTile {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2), format: format)
        let image = renderer.image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
        return ScreenTile(type: SHMsg.screenPacketAsPNG, x: x, y: y, pngData: image.pngData()!)
    }

    private func pixel(_ framebuffer: Framebuffer, x: Int, y: Int) -> (red: UInt8, green: UInt8, blue: UInt8) {
        guard let image = framebuffer.image,
              let data = image.dataProvider?.data,
              let ptr = CFDataGetBytePtr(data) else { return (0, 0, 0) }
        let offset = y * image.bytesPerRow + x * 4
        return (ptr[offset], ptr[offset + 1], ptr[offset + 2])
    }
}
