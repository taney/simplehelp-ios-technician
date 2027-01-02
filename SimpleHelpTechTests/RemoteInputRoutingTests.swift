import XCTest
@testable import SimpleHelpTech

final class RemoteInputRoutingTests: XCTestCase {
    override func setUp() {
        super.setUp()
        executionTimeAllowance = 20
    }

    func testProtocolButtonValuesMatchWebTechAndV2015() {
        XCTAssertEqual(SHMsg.buttonLeft, 1024)
        XCTAssertEqual(SHMsg.buttonRight, 4096)
        let left = SessionMessages.mouseButton(down: true, button: SHMsg.buttonLeft, native: 0, x: 10, y: 20)
        let right = SessionMessages.mouseButton(down: true, button: SHMsg.buttonRight, native: 2, x: 10, y: 20)
        XCTAssertEqual(left["nativebutton"] as? Int, 0)
        XCTAssertEqual(right["nativebutton"] as? Int, 2)
        XCTAssertEqual(left["button"] as? Int, 1024)
        XCTAssertEqual(right["button"] as? Int, 4096)
    }

    func testDirectFingerTapStaysLeftClickEvenIfPointerStateLeaks() {
        let leaked = RemoteInputRouter.fingerClick(pointerHovering: true, lastPointerNative: 2)
        XCTAssertEqual(leaked.button, SHMsg.buttonLeft)
        XCTAssertEqual(leaked.native, 0)
        XCTAssertFalse(leaked.isRightClick)
        XCTAssertEqual(RemoteInputRouter.click(for: .directFinger), leaked)
    }

    func testTwoFingerTapAndPointerSecondaryAreIsolatedRightClicks() {
        let twoFinger = RemoteInputRouter.click(for: .twoFingerTap)
        XCTAssertTrue(twoFinger.isRightClick)

        let primary = RemoteInputRouter.click(for: .indirectPointer(secondary: false))
        XCTAssertEqual(primary.button, SHMsg.buttonLeft)
        XCTAssertEqual(primary.native, 0)

        let secondary = RemoteInputRouter.click(for: .indirectPointer(secondary: true))
        XCTAssertTrue(secondary.isRightClick)
        XCTAssertNotEqual(primary, secondary)
    }

    func testAttachedContextMenuWouldTurnAFingerTapIntoARightClick() {
        XCTAssertTrue(
            RemoteInputRouter.contextMenuWouldSendRightClick(
                attached: true,
                pointerHovering: true,
                lastPointerNative: 0,
                directFingerTap: true
            )
        )
        XCTAssertFalse(
            RemoteInputRouter.contextMenuWouldSendRightClick(
                attached: false,
                pointerHovering: true,
                lastPointerNative: 2,
                directFingerTap: true
            )
        )
    }

    func testDirectTouchClickSerializesMoveDownUp() {
        let decision = RemoteInputRouter.click(for: .directFinger)
        let payloads = MouseClickSequence.payloads(x: 40, y: 80, button: decision.button, native: decision.native)
        XCTAssertTrue(MouseClickSequence.isOrderedClick(payloads, button: 1024, native: 0))
        XCTAssertEqual(payloads[0]["type"] as? Int, SHMsg.mouseMove)
        XCTAssertEqual(payloads[1]["type"] as? Int, SHMsg.mouseDown)
        XCTAssertEqual(payloads[2]["type"] as? Int, SHMsg.mouseUp)
    }

    @MainActor
    func testMouseSendSerializerPreservesMoveDownUpOrder() async {
        let serializer = MouseSendSerializer()
        var order: [String] = []
        serializer.enqueue {
            try? await Task.sleep(for: .milliseconds(30))
            order.append("move")
        }
        serializer.enqueue {
            order.append("down")
        }
        serializer.enqueue {
            order.append("up")
        }
        await serializer.waitUntilIdle()
        XCTAssertEqual(order, ["move", "down", "up"])
        XCTAssertEqual(serializer.completed, 3)
    }
}
