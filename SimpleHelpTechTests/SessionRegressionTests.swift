import UIKit
import XCTest
@testable import SimpleHelpTech

final class SessionRegressionTests: XCTestCase {
    private let displays = [
        RemoteDisplay(index: 0, logicalBounds: DisplayBounds(x: 0, y: 0, width: 4, height: 4), physicalWidth: 4, physicalHeight: 4),
        RemoteDisplay(index: 1, logicalBounds: DisplayBounds(x: 4, y: 0, width: 4, height: 4), physicalWidth: 4, physicalHeight: 4)
    ]

    func testIncomingDisplayMetadataKeepsExplicitMonitorChoice() {
        XCTAssertEqual(DisplayGeometry.retainedChoice(.display(1), displays: displays), .display(1))
        XCTAssertEqual(DisplayGeometry.retainedChoice(.all, displays: displays), .all)
        XCTAssertEqual(DisplayGeometry.retainedChoice(.display(1), displays: []), .display(1))
        XCTAssertEqual(DisplayGeometry.retainedChoice(.all, displays: []), .all)
    }

    func testMonitorTwoAndAllRenderTilesOntoVisibleCanvas() {
        let monitor2 = displays[1]
        let local = Framebuffer()
        local.resize(width: 4, height: 4, clear: true)
        XCTAssertEqual(
            DisplayGeometry.tileCoordinateSpace(tileX: 0, tileY: 0, display: monitor2, current: .absolute),
            .local
        )
        XCTAssertTrue(local.draw(tile: tile(x: 0, y: 0, color: .green), display: monitor2, coordinatesAreLocal: true))
        XCTAssertEqual(pixel(local, x: 0, y: 0).green, 255)

        let absolute = Framebuffer()
        absolute.resize(width: 4, height: 4, clear: true)
        XCTAssertEqual(
            DisplayGeometry.tileCoordinateSpace(tileX: 4, tileY: 0, display: monitor2, current: .absolute),
            .absolute
        )
        XCTAssertTrue(absolute.draw(tile: tile(x: 4, y: 0, color: .blue), display: monitor2))
        XCTAssertEqual(pixel(absolute, x: 0, y: 0).blue, 255)

        let all = DisplayGeometry.allMonitorsDisplay(from: displays)!
        let union = Framebuffer()
        union.resize(width: all.logicalBounds.width, height: all.logicalBounds.height, clear: true)
        XCTAssertTrue(union.draw(tile: tile(x: 0, y: 0, color: .red), display: all))
        XCTAssertTrue(union.draw(tile: tile(x: 4, y: 0, color: .green), display: all))
        XCTAssertEqual(pixel(union, x: 0, y: 0).red, 255)
        XCTAssertEqual(pixel(union, x: 4, y: 0).green, 255)
    }

    func testRoutineFrameUpdatesDoNotResetPanOrZoom() {
        let size = CGSize(width: 1920, height: 1080)
        XCTAssertFalse(
            CanvasViewportPolicy.shouldResetViewport(
                previousSize: size,
                nextSize: size,
                monitorChanged: false,
                userRequestedFit: false
            )
        )
        XCTAssertFalse(CanvasViewportPolicy.shouldRefitAfterLayout(containerSizeChanged: false, fitMode: false))
        XCTAssertFalse(CanvasViewportPolicy.shouldRefitAfterLayout(containerSizeChanged: true, fitMode: false))
        XCTAssertTrue(CanvasViewportPolicy.shouldRefitAfterLayout(containerSizeChanged: true, fitMode: true))
        XCTAssertTrue(
            CanvasViewportPolicy.shouldResetViewport(
                previousSize: size,
                nextSize: CGSize(width: 3840, height: 1080),
                monitorChanged: true,
                userRequestedFit: false
            )
        )
    }

    func testTelemetryTicksDoNotRebuildTheSessionMenu() {
        XCTAssertFalse(SessionChromeIsolation.menuRebuildsOnTelemetryTick())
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
