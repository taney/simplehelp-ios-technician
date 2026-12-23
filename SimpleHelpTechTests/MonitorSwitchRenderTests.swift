import UIKit
import XCTest
@testable import SimpleHelpTech

final class MonitorSwitchRenderTests: XCTestCase {
    func testMonitorSwitchClearsPreviousMonitorAndPlacesTilesAtLocalOrigin() {
        let monitor1 = RemoteDisplay(
            index: 0,
            logicalBounds: DisplayBounds(x: 0, y: 0, width: 4, height: 4),
            physicalWidth: 4,
            physicalHeight: 4
        )
        let monitor2 = RemoteDisplay(
            index: 1,
            logicalBounds: DisplayBounds(x: 4, y: 0, width: 4, height: 4),
            physicalWidth: 4,
            physicalHeight: 4
        )
        let framebuffer = Framebuffer()
        framebuffer.resize(width: 4, height: 4, clear: true)
        XCTAssertTrue(framebuffer.draw(tile: tile(x: 0, y: 0, color: .red), display: monitor1))
        XCTAssertEqual(pixel(framebuffer, x: 0, y: 0).red, 255)

        framebuffer.resize(width: 4, height: 4, clear: true)
        XCTAssertEqual(pixel(framebuffer, x: 0, y: 0).red, 0)
        // Tiles outside Monitor 2's absolute bounds are placed as local coordinates.
        // Absolute Monitor 2 tiles still land at the origin.
        XCTAssertTrue(framebuffer.draw(tile: tile(x: 0, y: 0, color: .red), display: monitor2))
        XCTAssertEqual(pixel(framebuffer, x: 0, y: 0).red, 255)
        framebuffer.resize(width: 4, height: 4, clear: true)
        XCTAssertTrue(framebuffer.draw(tile: tile(x: 4, y: 0, color: .green), display: monitor2))
        let placed = pixel(framebuffer, x: 0, y: 0)
        XCTAssertEqual(placed.green, 255)
        XCTAssertEqual(placed.red, 0)
        XCTAssertFalse(framebuffer.draw(tile: tile(x: 20, y: 20, color: .blue), display: monitor2))
    }

    func testNegativeMonitorOriginDrawsAtFramebufferOrigin() {
        let left = RemoteDisplay(
            index: 1,
            logicalBounds: DisplayBounds(x: -4, y: -2, width: 4, height: 4),
            physicalWidth: 4,
            physicalHeight: 4
        )
        let framebuffer = Framebuffer()
        framebuffer.resize(width: 4, height: 4, clear: true)
        XCTAssertTrue(framebuffer.draw(tile: tile(x: -4, y: -2, color: .blue), display: left))
        XCTAssertEqual(pixel(framebuffer, x: 0, y: 0).blue, 255)
        framebuffer.resize(width: 4, height: 4, clear: true)
        XCTAssertTrue(framebuffer.draw(tile: tile(x: 0, y: 0, color: .red), display: left))
        XCTAssertEqual(pixel(framebuffer, x: 0, y: 0).red, 255)
        XCTAssertFalse(framebuffer.draw(tile: tile(x: 20, y: 20, color: .green), display: left))
    }

    func testAllMonitorsKeepsBothDisplaysInUnionCanvas() {
        let displays = [
            RemoteDisplay(index: 0, logicalBounds: DisplayBounds(x: 0, y: 0, width: 4, height: 4), physicalWidth: 4, physicalHeight: 4),
            RemoteDisplay(index: 1, logicalBounds: DisplayBounds(x: 4, y: 0, width: 4, height: 4), physicalWidth: 4, physicalHeight: 4)
        ]
        let all = DisplayGeometry.allMonitorsDisplay(from: displays)!
        let framebuffer = Framebuffer()
        framebuffer.resize(width: all.logicalBounds.width, height: all.logicalBounds.height, clear: true)
        XCTAssertTrue(framebuffer.draw(tile: tile(x: 0, y: 0, color: .red), display: all))
        XCTAssertTrue(framebuffer.draw(tile: tile(x: 4, y: 0, color: .green), display: all))
        XCTAssertEqual(pixel(framebuffer, x: 0, y: 0).red, 255)
        XCTAssertEqual(pixel(framebuffer, x: 4, y: 0).green, 255)
    }

    func testMonitorTwoAndAllMapTapsToVirtualDesktopCoordinates() {
        let monitor2 = MouseMapping.absolute(localX: 10, localY: 20, originX: 1920, originY: 0)
        XCTAssertEqual(monitor2.x, 1930)
        XCTAssertEqual(monitor2.y, 20)

        let leftMonitor = MouseMapping.absolute(localX: 10, localY: 20, originX: -1920, originY: -40)
        XCTAssertEqual(leftMonitor.x, -1910)
        XCTAssertEqual(leftMonitor.y, -20)

        let all = MouseMapping.absolute(localX: 1930, localY: 20, originX: 0, originY: 0)
        XCTAssertEqual(all.x, 1930)
        XCTAssertEqual(all.y, 20)
    }

    func testSelectMonitorSendsGrabContinuousAndForceResend() {
        let monitor2 = RemoteDisplay(
            index: 1,
            logicalBounds: DisplayBounds(x: 1920, y: 0, width: 1920, height: 1080),
            physicalWidth: 1920,
            physicalHeight: 1080
        )
        let payloads = DisplayGeometry.monitorSwitchPayloads(for: monitor2, quality: .crisp)
        XCTAssertEqual(payloads.count, 3)
        XCTAssertEqual(payloads[0]["type"] as? Int, SHMsg.screenGrab)
        let area = payloads[0]["grabArea"] as? [String: Int]
        XCTAssertEqual(area?["x"], 1920)
        XCTAssertEqual(area?["y"], 0)
        XCTAssertEqual(area?["width"], 1920)
        XCTAssertEqual(area?["height"], 1080)
        XCTAssertEqual(payloads[1]["type"] as? Int, SHMsg.screenContinuous)
        XCTAssertEqual(payloads[1]["continuousSend"] as? Bool, true)
        XCTAssertEqual(payloads[2]["type"] as? Int, SHMsg.screenForceResendAll)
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
