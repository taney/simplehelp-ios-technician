import Combine
import UIKit
import XCTest
@testable import SimpleHelpTech

final class SessionPerformanceTests: XCTestCase {
    func testFramebufferSnapshotsOnceAfterManyTiles() {
        let display = RemoteDisplay(
            index: 0,
            logicalBounds: DisplayBounds(x: 0, y: 0, width: 8, height: 8),
            physicalWidth: 8,
            physicalHeight: 8
        )
        let framebuffer = Framebuffer()
        framebuffer.resize(width: 8, height: 8, clear: true)
        for x in stride(from: 0, to: 8, by: 2) {
            XCTAssertTrue(framebuffer.draw(tile: tile(x: x, y: 0, color: .red), display: display))
        }
        XCTAssertNotNil(framebuffer.snapshot())
        XCTAssertEqual(pixel(framebuffer, x: 0, y: 0).red, 255)
        XCTAssertEqual(pixel(framebuffer, x: 6, y: 0).red, 255)
    }

    @MainActor
    func testPointerMovesDoNotRepublishLivePerformanceUntilAFrameArrives() {
        let live = SessionLiveState()
        var publishes = 0
        let cancellable = live.objectWillChange.sink { _ in publishes += 1 }
        live.noteInput()
        live.noteInput()
        XCTAssertEqual(publishes, 0)
        live.noteFrame()
        XCTAssertGreaterThan(publishes, 0)
        XCTAssertGreaterThan(live.performance.latencyMs, 0)
        cancellable.cancel()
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
