import SwiftUI
import UIKit

struct RemoteCanvasView: UIViewRepresentable {
    @ObservedObject var session: SessionClient
    var fitToken: Int
    var oneToOneToken: Int
    @Environment(\.displayScale) private var displayScale

    func makeUIView(context: Context) -> RemoteCanvasContainer {
        let view = RemoteCanvasContainer()
        view.session = session
        view.isUserInteractionEnabled = true
        return view
    }

    func updateUIView(_ uiView: RemoteCanvasContainer, context: Context) {
        uiView.session = session
        uiView.inputMode = session.inputMode
        uiView.displayScale = displayScale
        uiView.isUserInteractionEnabled = true
        let displaySize = session.selectedDisplay?.logicalBounds.cgSize
            ?? CGSize(width: session.framebuffer.width, height: session.framebuffer.height)
        uiView.updateImage(session.framebufferImage, displaySize: displaySize)
        uiView.updateCursor(session.cursor, visible: session.inputMode == .trackpad)
        if context.coordinator.lastFit != fitToken {
            context.coordinator.lastFit = fitToken
            uiView.zoomToFit()
        }
        if context.coordinator.lastOneToOne != oneToOneToken {
            context.coordinator.lastOneToOne = oneToOneToken
            uiView.zoomToOneToOne()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var lastFit = 0
        var lastOneToOne = 0
    }
}

final class RemoteCanvasContainer: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    weak var session: SessionClient?
    var displayScale: CGFloat = 2
    var inputMode: SessionInputMode = .trackpad {
        didSet { applyInputMode() }
    }
    private var lastLayoutSize: CGSize = .zero

    private let scrollView = UIScrollView()
    private let imageView = UIImageView()
    private let cursorView = UIView()
    private let touchOverlay = CanvasTouchOverlay()
    private var displaySize: CGSize = .zero
    private var lastTrackpadPoint: CGPoint?
    private var dragActive = false
    private var wheelAccumulator: CGFloat = 0
    private var touchBeganAt: Date?
    private var touchBeganPoint: CGPoint?
    private var longPressWork: DispatchWorkItem?

    private lazy var pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
    private lazy var twoFingerTap = UITapGestureRecognizer(target: self, action: #selector(handleTwoFingerTap(_:)))
    private lazy var twoFingerPan = UIPanGestureRecognizer(target: self, action: #selector(handleTwoFingerPan(_:)))

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isMultipleTouchEnabled = true
        isUserInteractionEnabled = true
        scrollView.delegate = self
        scrollView.minimumZoomScale = 0.2
        scrollView.maximumZoomScale = 6
        scrollView.backgroundColor = .black
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.bouncesZoom = true
        scrollView.delaysContentTouches = false
        scrollView.canCancelContentTouches = false
        scrollView.isUserInteractionEnabled = true
        scrollView.panGestureRecognizer.isEnabled = false
        addSubview(scrollView)

        imageView.contentMode = .scaleToFill
        imageView.isUserInteractionEnabled = false
        imageView.layer.magnificationFilter = .nearest
        scrollView.addSubview(imageView)

        cursorView.backgroundColor = UIColor.systemYellow.withAlphaComponent(0.9)
        cursorView.layer.cornerRadius = 7
        cursorView.layer.borderColor = UIColor.black.cgColor
        cursorView.layer.borderWidth = 1
        cursorView.isUserInteractionEnabled = false
        cursorView.frame = CGRect(x: 0, y: 0, width: 14, height: 14)
        let crosshair = UIView(frame: CGRect(x: 6, y: -6, width: 2, height: 26))
        crosshair.backgroundColor = .white
        crosshair.isUserInteractionEnabled = false
        let crosshairH = UIView(frame: CGRect(x: -6, y: 6, width: 26, height: 2))
        crosshairH.backgroundColor = .white
        crosshairH.isUserInteractionEnabled = false
        cursorView.addSubview(crosshair)
        cursorView.addSubview(crosshairH)
        addSubview(cursorView)

        touchOverlay.backgroundColor = .clear
        touchOverlay.isUserInteractionEnabled = true
        touchOverlay.isMultipleTouchEnabled = true
        touchOverlay.container = self
        addSubview(touchOverlay)

        twoFingerTap.numberOfTouchesRequired = 2
        twoFingerPan.minimumNumberOfTouches = 2
        twoFingerPan.maximumNumberOfTouches = 2
        for gesture in [pinch, twoFingerTap, twoFingerPan] {
            gesture.delegate = self
            gesture.cancelsTouchesInView = false
            touchOverlay.addGestureRecognizer(gesture)
        }
        applyInputMode()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        scrollView.frame = bounds
        touchOverlay.frame = bounds
        imageView.contentScaleFactor = displayScale
        if displaySize != .zero, imageView.bounds.size != displaySize {
            imageView.frame = CGRect(origin: .zero, size: displaySize)
            scrollView.contentSize = displaySize
        }
        if bounds.size != lastLayoutSize {
            lastLayoutSize = bounds.size
            if displaySize != .zero {
                zoomToFit()
            }
        }
        updateCursor(session?.cursor ?? .zero, visible: inputMode == .trackpad)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }

    func updateImage(_ image: UIImage?, displaySize: CGSize) {
        imageView.image = image
        if displaySize.width > 1, displaySize.height > 1, displaySize != self.displaySize {
            self.displaySize = displaySize
            imageView.frame = CGRect(origin: .zero, size: displaySize)
            scrollView.contentSize = displaySize
            zoomToFit()
        }
    }

    func updateCursor(_ point: CGPoint, visible: Bool) {
        cursorView.isHidden = !visible
        let viewPoint = imageView.convert(point, to: self)
        cursorView.center = viewPoint
        bringSubviewToFront(cursorView)
        bringSubviewToFront(touchOverlay)
    }

    func zoomToFit() {
        guard displaySize.width > 0, displaySize.height > 0, bounds.width > 0, bounds.height > 0 else { return }
        let scale = min(bounds.width / displaySize.width, bounds.height / displaySize.height)
        scrollView.minimumZoomScale = min(scale, 1) * 0.5
        scrollView.setZoomScale(scale, animated: false)
        centerContent()
        updateCursor(session?.cursor ?? .zero, visible: inputMode == .trackpad)
    }

    func zoomToOneToOne() {
        scrollView.setZoomScale(1, animated: true)
        centerContent()
    }

    func handleTouchesBegan(_ touches: Set<UITouch>, event: UIEvent?) {
        guard let touch = touches.first, touches.count == 1 else { return }
        let viewPoint = touch.location(in: self)
        DiagnosticsLog.shared.log("touch", "began mode=\(inputMode.rawValue) view=\(Int(viewPoint.x)),\(Int(viewPoint.y))")
        touchBeganAt = Date()
        touchBeganPoint = viewPoint
        lastTrackpadPoint = viewPoint
        dragActive = false
        scheduleLongPress()
        if inputMode == .direct, let remote = remotePoint(fromView: viewPoint) {
            session?.sendMouseMove(x: Int(remote.x), y: Int(remote.y))
            showRipple(at: viewPoint)
        }
    }

    func handleTouchesMoved(_ touches: Set<UITouch>, event: UIEvent?) {
        guard let session, let touch = touches.first, touches.count == 1 else { return }
        let viewPoint = touch.location(in: self)
        if let start = touchBeganPoint, hypot(viewPoint.x - start.x, viewPoint.y - start.y) > 8 {
            cancelLongPress()
        }
        if inputMode == .direct {
            guard let remote = remotePoint(fromView: viewPoint) else { return }
            session.sendMouseMove(x: Int(remote.x), y: Int(remote.y))
            return
        }
        let previous = lastTrackpadPoint ?? viewPoint
        let dx = viewPoint.x - previous.x
        let dy = viewPoint.y - previous.y
        lastTrackpadPoint = viewPoint
        let next = CGPoint(
            x: session.cursor.x + dx / max(scrollView.zoomScale, 0.2),
            y: session.cursor.y + dy / max(scrollView.zoomScale, 0.2)
        )
        session.sendMouseMove(x: Int(next.x), y: Int(next.y))
        updateCursor(session.cursor, visible: true)
    }

    func handleTouchesEnded(_ touches: Set<UITouch>, event: UIEvent?) {
        guard let session, let touch = touches.first else { return }
        cancelLongPress()
        let viewPoint = touch.location(in: self)
        DiagnosticsLog.shared.log("touch", "ended mode=\(inputMode.rawValue) view=\(Int(viewPoint.x)),\(Int(viewPoint.y)) drag=\(dragActive)")
        if dragActive {
            let target = inputMode == .direct ? remotePoint(fromView: viewPoint) : session.cursor
            if let target {
                session.sendMouseButton(down: false, button: SHMsg.buttonLeft, native: 0, x: Int(target.x), y: Int(target.y))
            }
            dragActive = false
            lastTrackpadPoint = nil
            touchBeganAt = nil
            touchBeganPoint = nil
            return
        }
        let moved = {
            guard let start = touchBeganPoint else { return false }
            return hypot(viewPoint.x - start.x, viewPoint.y - start.y) > 10
        }()
        if !moved {
            let target: CGPoint?
            if inputMode == .direct {
                target = remotePoint(fromView: viewPoint)
                showRipple(at: viewPoint)
            } else {
                target = session.cursor
            }
            if let target {
                click(at: target, button: SHMsg.buttonLeft, native: 0)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        }
        lastTrackpadPoint = nil
        touchBeganAt = nil
        touchBeganPoint = nil
    }

    func handleTouchesCancelled() {
        cancelLongPress()
        if dragActive, let session {
            session.sendMouseButton(down: false, button: SHMsg.buttonLeft, native: 0, x: Int(session.cursor.x), y: Int(session.cursor.y))
        }
        dragActive = false
        lastTrackpadPoint = nil
        touchBeganAt = nil
        touchBeganPoint = nil
    }

    private func applyInputMode() {
        updateCursor(session?.cursor ?? .zero, visible: inputMode == .trackpad)
    }

    private func centerContent() {
        let offsetX = max((scrollView.bounds.width - scrollView.contentSize.width) * 0.5, 0)
        let offsetY = max((scrollView.bounds.height - scrollView.contentSize.height) * 0.5, 0)
        scrollView.contentInset = UIEdgeInsets(top: offsetY, left: offsetX, bottom: 0, right: 0)
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        if gesture.state == .changed || gesture.state == .ended {
            let next = min(max(scrollView.zoomScale * gesture.scale, scrollView.minimumZoomScale), scrollView.maximumZoomScale)
            scrollView.setZoomScale(next, animated: false)
            gesture.scale = 1
            centerContent()
        }
    }

    @objc private func handleTwoFingerPan(_ gesture: UIPanGestureRecognizer) {
        guard let session else { return }
        let translation = gesture.translation(in: self)
        if gesture.state == .began {
            wheelAccumulator = 0
        }
        wheelAccumulator += translation.y
        gesture.setTranslation(.zero, in: self)
        let notches = Int(wheelAccumulator / 20)
        if notches != 0 {
            session.sendWheel(notches)
            wheelAccumulator -= CGFloat(notches) * 20
        }
    }

    @objc private func handleTwoFingerTap(_ gesture: UITapGestureRecognizer) {
        guard let session, gesture.state == .ended else { return }
        let viewPoint = gesture.location(in: self)
        let target = inputMode == .direct ? remotePoint(fromView: viewPoint) : session.cursor
        guard let target else { return }
        click(at: target, button: SHMsg.buttonRight, native: 2)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private func click(at point: CGPoint, button: Int, native: Int) {
        session?.sendMouseMove(x: Int(point.x), y: Int(point.y))
        session?.sendMouseButton(down: true, button: button, native: native, x: Int(point.x), y: Int(point.y))
        session?.sendMouseButton(down: false, button: button, native: native, x: Int(point.x), y: Int(point.y))
    }

    private func remotePoint(fromView viewPoint: CGPoint) -> CGPoint? {
        let imagePoint = convert(viewPoint, to: imageView)
        let size = displaySize == .zero ? imageView.bounds.size : displaySize
        return MouseMapping.canvasPoint(inImage: imagePoint, displaySize: size)
    }

    private func scheduleLongPress() {
        cancelLongPress()
        let work = DispatchWorkItem { [weak self] in
            self?.beginDrag()
        }
        longPressWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
    }

    private func cancelLongPress() {
        longPressWork?.cancel()
        longPressWork = nil
    }

    private func beginDrag() {
        guard let session, !dragActive else { return }
        dragActive = true
        let target: CGPoint?
        if inputMode == .direct, let point = touchBeganPoint {
            target = remotePoint(fromView: point)
        } else {
            target = session.cursor
        }
        guard let target else { return }
        session.sendMouseMove(x: Int(target.x), y: Int(target.y))
        session.sendMouseButton(down: true, button: SHMsg.buttonLeft, native: 0, x: Int(target.x), y: Int(target.y))
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        DiagnosticsLog.shared.log("touch", "long-press drag began")
    }

    private func showRipple(at point: CGPoint) {
        let ripple = UIView(frame: CGRect(x: 0, y: 0, width: 18, height: 18))
        ripple.center = point
        ripple.backgroundColor = UIColor.white.withAlphaComponent(0.35)
        ripple.layer.cornerRadius = 9
        ripple.isUserInteractionEnabled = false
        addSubview(ripple)
        UIView.animate(withDuration: 0.28, animations: {
            ripple.transform = CGAffineTransform(scaleX: 2.4, y: 2.4)
            ripple.alpha = 0
        }, completion: { _ in
            ripple.removeFromSuperview()
        })
    }
}

final class CanvasTouchOverlay: UIView {
    weak var container: RemoteCanvasContainer?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        container?.handleTouchesBegan(touches, event: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        container?.handleTouchesMoved(touches, event: event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        container?.handleTouchesEnded(touches, event: event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        container?.handleTouchesCancelled()
    }
}
