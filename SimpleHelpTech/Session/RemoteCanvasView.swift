import SwiftUI
import UIKit

struct RemoteCanvasView: UIViewRepresentable {
    @ObservedObject var session: SessionClient
    @ObservedObject var live: SessionLiveState
    var fitToken: Int
    var oneToOneToken: Int
    var chromeExclusions: [CGRect]
    var keyboardOverlap: CGFloat = 0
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
        uiView.chromeExclusions = chromeExclusions
        uiView.keyboardOverlap = keyboardOverlap
        uiView.isUserInteractionEnabled = true
        let displaySize = session.selectedDisplay?.logicalBounds.cgSize
            ?? CGSize(width: session.framebuffer.width, height: session.framebuffer.height)
        let monitorKey = session.monitorChoice.storageKey
        if context.coordinator.lastMonitorKey != monitorKey {
            if let previous = context.coordinator.lastMonitorKey, let choice = MonitorChoice.parse(previous) {
                session.viewportMemory.save(choice, viewport: uiView.currentViewport())
            }
            context.coordinator.lastMonitorKey = monitorKey
            context.coordinator.lastImage = live.framebufferImage
            uiView.updateImage(live.framebufferImage, displaySize: displaySize, resetViewport: true)
            if let saved = session.viewportMemory.restore(session.monitorChoice) {
                uiView.applyViewport(saved)
            } else {
                uiView.zoomToFit()
            }
        } else if context.coordinator.lastImage !== live.framebufferImage {
            context.coordinator.lastImage = live.framebufferImage
            uiView.updateImage(live.framebufferImage, displaySize: displaySize, resetViewport: false)
        }
        uiView.updateCursor(live.cursor, visible: session.inputMode == .trackpad || uiView.pointerHovering)
        if context.coordinator.lastFit != fitToken {
            context.coordinator.lastFit = fitToken
            uiView.zoomToFit()
        }
        if context.coordinator.lastOneToOne != oneToOneToken {
            context.coordinator.lastOneToOne = oneToOneToken
            uiView.zoomToOneToOne()
        }
        uiView.ensureCursorVisibleAboveKeyboard()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var lastFit = 0
        var lastOneToOne = 0
        var lastMonitorKey: String?
        var lastImage: UIImage?
    }
}

final class RemoteCanvasContainer: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate, UIPointerInteractionDelegate {
    weak var session: SessionClient?
    var displayScale: CGFloat = 2
    var chromeExclusions: [CGRect] = []
    var keyboardOverlap: CGFloat = 0
    var pointerHovering = false
    var inputMode: SessionInputMode = .trackpad {
        didSet { applyInputMode() }
    }
    private var lastLayoutSize: CGSize = .zero
    private var fitScale: CGFloat = 1
    private var lastFitMode = true

    private let scrollView = UIScrollView()
    private let imageView = UIImageView()
    private let cursorView = PointerCursorView()
    private let touchOverlay = CanvasTouchOverlay()
    private var displaySize: CGSize = .zero
    private var lastTrackpadPoint: CGPoint?
    private var dragActive = false
    private var pointerDragActive = false
    private var wheelAccumulator: CGFloat = 0
    private var hardwareWheelAccumulator: CGFloat = 0
    private var touchBeganAt: Date?
    private var touchBeganPoint: CGPoint?
    private var longPressWork: DispatchWorkItem?
    private var lastPointerButton: Int = SHMsg.buttonLeft
    private var lastPointerNative: Int = 0
    private var activeFingerTouches = 0
    private var suppressFingerClick = false

    private lazy var pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
    private lazy var twoFingerTap = UITapGestureRecognizer(target: self, action: #selector(handleTwoFingerTap(_:)))
    private lazy var twoFingerPan = UIPanGestureRecognizer(target: self, action: #selector(handleTwoFingerPan(_:)))
    private lazy var hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
    private lazy var hardwareScroll = UIPanGestureRecognizer(target: self, action: #selector(handleHardwareScroll(_:)))
    private lazy var pointerInteraction = UIPointerInteraction(delegate: self)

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

        cursorView.isUserInteractionEnabled = false
        addSubview(cursorView)

        touchOverlay.backgroundColor = .clear
        touchOverlay.isUserInteractionEnabled = true
        touchOverlay.isMultipleTouchEnabled = true
        touchOverlay.container = self
        addSubview(touchOverlay)

        twoFingerTap.numberOfTouchesRequired = 2
        twoFingerTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        twoFingerPan.minimumNumberOfTouches = 2
        twoFingerPan.maximumNumberOfTouches = 2
        twoFingerPan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        hardwareScroll.allowedScrollTypesMask = .all
        hardwareScroll.maximumNumberOfTouches = 0
        for gesture in [pinch, twoFingerTap, twoFingerPan, hover, hardwareScroll] {
            gesture.delegate = self
            gesture.cancelsTouchesInView = false
            touchOverlay.addGestureRecognizer(gesture)
        }
        touchOverlay.addInteraction(pointerInteraction)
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
            let containerChanged = lastLayoutSize != .zero
            lastLayoutSize = bounds.size
            if displaySize != .zero, CanvasViewportPolicy.shouldRefitAfterLayout(containerSizeChanged: containerChanged || lastFitMode, fitMode: lastFitMode) {
                zoomToFit()
            }
        }
        updateCursor(session?.cursor ?? .zero, visible: inputMode == .trackpad || pointerHovering)
        ensureCursorVisibleAboveKeyboard()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }

    func updateImage(_ image: UIImage?, displaySize: CGSize, resetViewport: Bool = true) {
        imageView.image = image
        let sizeChanged = displaySize.width > 1 && displaySize.height > 1 && displaySize != self.displaySize
        if sizeChanged || resetViewport {
            if displaySize.width > 1, displaySize.height > 1 {
                self.displaySize = displaySize
                imageView.frame = CGRect(origin: .zero, size: displaySize)
                scrollView.contentSize = displaySize
            }
            if CanvasViewportPolicy.shouldResetViewport(
                previousSize: self.displaySize,
                nextSize: displaySize,
                monitorChanged: resetViewport,
                userRequestedFit: false
            ) || resetViewport {
                zoomToFit()
            }
        }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if chromeExclusions.contains(where: { $0.contains(point) }) {
            return nil
        }
        return super.hitTest(point, with: event)
    }

    func updateCursor(_ point: CGPoint, visible: Bool) {
        cursorView.isHidden = !visible
        let tip = imageView.convert(point, to: self)
        let origin = SessionChrome.pointerHotspotOrigin(for: tip)
        cursorView.frame = CGRect(origin: origin, size: PointerCursorView.size)
        cursorView.applyScale(displayScale)
        bringSubviewToFront(cursorView)
        bringSubviewToFront(touchOverlay)
    }

    func currentViewport() -> CanvasViewport {
        CanvasViewport(
            zoomScale: scrollView.zoomScale,
            offsetX: scrollView.contentOffset.x,
            offsetY: scrollView.contentOffset.y,
            fitMode: lastFitMode
        )
    }

    func applyViewport(_ viewport: CanvasViewport) {
        guard displaySize.width > 0, displaySize.height > 0 else { return }
        lastFitMode = viewport.fitMode
        if viewport.fitMode || viewport.zoomScale <= 0 {
            zoomToFit()
            return
        }
        let scale = min(max(viewport.zoomScale, scrollView.minimumZoomScale), scrollView.maximumZoomScale)
        scrollView.setZoomScale(scale, animated: false)
        centerContent()
        let maxX = max(scrollView.contentSize.width - scrollView.bounds.width, 0)
        let maxY = max(scrollView.contentSize.height - scrollView.bounds.height, 0)
        scrollView.contentOffset = CGPoint(
            x: min(max(viewport.offsetX, 0), maxX),
            y: min(max(viewport.offsetY, 0), maxY)
        )
        updateCursor(session?.cursor ?? .zero, visible: inputMode == .trackpad || pointerHovering)
    }

    func zoomToFit() {
        guard displaySize.width > 0, displaySize.height > 0, bounds.width > 0, bounds.height > 0 else { return }
        let scale = min(bounds.width / displaySize.width, bounds.height / displaySize.height)
        fitScale = scale
        lastFitMode = true
        scrollView.minimumZoomScale = min(scale, 1) * 0.5
        scrollView.setZoomScale(scale, animated: false)
        centerContent()
        updateCursor(session?.cursor ?? .zero, visible: inputMode == .trackpad || pointerHovering)
    }

    func zoomToOneToOne() {
        lastFitMode = false
        scrollView.setZoomScale(1, animated: true)
        centerContent()
    }

    func ensureCursorVisibleAboveKeyboard() {
        guard keyboardOverlap > 1, let session else { return }
        let cursorInView = imageView.convert(session.cursor, to: self)
        let next = KeyboardAutoPan.adjustedOffset(
            current: scrollView.contentOffset,
            cursorInView: cursorInView,
            viewportHeight: bounds.height,
            keyboardOverlap: keyboardOverlap
        )
        guard next != scrollView.contentOffset else { return }
        lastFitMode = false
        let maxY = max(scrollView.contentSize.height - scrollView.bounds.height + keyboardOverlap, 0)
        scrollView.contentOffset = CGPoint(x: scrollView.contentOffset.x, y: min(max(next.y, 0), maxY))
        updateCursor(session.cursor, visible: inputMode == .trackpad || pointerHovering)
    }

    func handleTouchesBegan(_ touches: Set<UITouch>, event: UIEvent?) {
        guard let touch = touches.first, touches.count == 1 else { return }
        let viewPoint = touch.location(in: self)
        DiagnosticsLog.shared.log("touch", "began mode=\(inputMode.rawValue) view=\(Int(viewPoint.x)),\(Int(viewPoint.y))")
        touchBeganAt = Date()
        touchBeganPoint = viewPoint
        lastTrackpadPoint = viewPoint
        dragActive = false
        if isPointerTouch(touch) {
            resetFingerClickState()
            handlePointerBegan(touch, event: event, viewPoint: viewPoint)
            return
        }
        activeFingerTouches += 1
        if activeFingerTouches > 1 || liveFingerCount(in: event) > 1 {
            suppressFingerClick = true
            cancelLongPress()
        }
        // Finger taps must not inherit pointer hover or a previous secondary click.
        pointerHovering = false
        lastPointerButton = SHMsg.buttonLeft
        lastPointerNative = 0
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
        if isPointerTouch(touch) {
            handlePointerMoved(viewPoint: viewPoint)
            return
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
        if isPointerTouch(touch) {
            handlePointerEnded(viewPoint: viewPoint)
            return
        }
        activeFingerTouches = max(activeFingerTouches - 1, 0)
        if suppressFingerClick {
            if activeFingerTouches == 0 {
                suppressFingerClick = false
            }
            lastTrackpadPoint = nil
            touchBeganAt = nil
            touchBeganPoint = nil
            return
        }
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
                let decision = RemoteInputRouter.fingerClick(
                    pointerHovering: pointerHovering,
                    lastPointerNative: lastPointerNative
                )
                click(at: target, button: decision.button, native: decision.native)
                let ripplePoint = inputMode == .direct ? viewPoint : imageView.convert(session.cursor, to: self)
                showRipple(at: ripplePoint)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        }
        lastTrackpadPoint = nil
        touchBeganAt = nil
        touchBeganPoint = nil
    }

    func handleTouchesCancelled() {
        cancelLongPress()
        if let session {
            if pointerDragActive {
                session.sendMouseButton(down: false, button: lastPointerButton, native: lastPointerNative, x: Int(session.cursor.x), y: Int(session.cursor.y))
            } else if dragActive {
                session.sendMouseButton(down: false, button: SHMsg.buttonLeft, native: 0, x: Int(session.cursor.x), y: Int(session.cursor.y))
            }
        }
        dragActive = false
        pointerDragActive = false
        resetFingerClickState()
        lastTrackpadPoint = nil
        touchBeganAt = nil
        touchBeganPoint = nil
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        UIPointerStyle.hidden()
    }

    private func isPointerTouch(_ touch: UITouch) -> Bool {
        touch.type == .indirectPointer
    }

    private func liveFingerCount(in event: UIEvent?) -> Int {
        (event?.allTouches ?? []).filter { touch in
            touch.type == .direct && touch.phase != .ended && touch.phase != .cancelled
        }.count
    }

    private func resetFingerClickState() {
        activeFingerTouches = 0
        suppressFingerClick = false
    }

    private func handlePointerBegan(_ touch: UITouch, event: UIEvent?, viewPoint: CGPoint) {
        pointerHovering = true
        let secondary = event?.buttonMask.contains(.secondary) == true
        let decision = RemoteInputRouter.click(for: .indirectPointer(secondary: secondary))
        lastPointerButton = decision.button
        lastPointerNative = decision.native
        guard let remote = remotePoint(fromView: viewPoint) ?? session?.cursor else { return }
        session?.sendMouseMove(x: Int(remote.x), y: Int(remote.y))
        session?.sendMouseButton(down: true, button: lastPointerButton, native: lastPointerNative, x: Int(remote.x), y: Int(remote.y))
        pointerDragActive = true
        updateCursor(session?.cursor ?? remote, visible: true)
    }

    private func handlePointerMoved(viewPoint: CGPoint) {
        guard let remote = remotePoint(fromView: viewPoint) else { return }
        session?.sendMouseMove(x: Int(remote.x), y: Int(remote.y))
        updateCursor(session?.cursor ?? remote, visible: true)
    }

    private func handlePointerEnded(viewPoint: CGPoint) {
        let remote = remotePoint(fromView: viewPoint) ?? session?.cursor
        if pointerDragActive, let remote {
            session?.sendMouseButton(down: false, button: lastPointerButton, native: lastPointerNative, x: Int(remote.x), y: Int(remote.y))
        }
        pointerDragActive = false
        lastTrackpadPoint = nil
        touchBeganAt = nil
        touchBeganPoint = nil
    }

    private func applyInputMode() {
        updateCursor(session?.cursor ?? .zero, visible: inputMode == .trackpad || pointerHovering)
    }

    private func centerContent() {
        let offsetX = max((scrollView.bounds.width - scrollView.contentSize.width) * 0.5, 0)
        let offsetY = max((scrollView.bounds.height - scrollView.contentSize.height) * 0.5, 0)
        scrollView.contentInset = UIEdgeInsets(top: offsetY, left: offsetX, bottom: keyboardOverlap, right: 0)
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        if gesture.state == .changed || gesture.state == .ended {
            lastFitMode = false
            let next = min(max(scrollView.zoomScale * gesture.scale, scrollView.minimumZoomScale), scrollView.maximumZoomScale)
            scrollView.setZoomScale(next, animated: false)
            gesture.scale = 1
            centerContent()
        }
    }

    @objc private func handleTwoFingerPan(_ gesture: UIPanGestureRecognizer) {
        guard let session else { return }
        let translation = gesture.translation(in: self)
        let contentWider = scrollView.contentSize.width > scrollView.bounds.width + 1
        let contentTaller = scrollView.contentSize.height > scrollView.bounds.height + 1
        if scrollView.zoomScale > fitScale + 0.04 || contentWider || contentTaller {
            var offset = scrollView.contentOffset
            offset.x -= translation.x
            offset.y -= translation.y
            let maxX = max(scrollView.contentSize.width - scrollView.bounds.width, 0)
            let maxY = max(scrollView.contentSize.height - scrollView.bounds.height, 0)
            offset.x = min(max(offset.x, 0), maxX)
            offset.y = min(max(offset.y, 0), maxY)
            scrollView.contentOffset = offset
            lastFitMode = false
            gesture.setTranslation(.zero, in: self)
            return
        }
        if gesture.state == .began {
            wheelAccumulator = 0
        }
        wheelAccumulator += translation.y
        gesture.setTranslation(.zero, in: self)
        sendWheelNotches(from: &wheelAccumulator)
        _ = session
    }

    @objc private func handleHardwareScroll(_ gesture: UIPanGestureRecognizer) {
        if gesture.state == .began {
            hardwareWheelAccumulator = 0
        }
        let translation = gesture.translation(in: self)
        hardwareWheelAccumulator += translation.y
        gesture.setTranslation(.zero, in: self)
        sendWheelNotches(from: &hardwareWheelAccumulator, pixelsPerNotch: 12)
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        let viewPoint = gesture.location(in: self)
        switch gesture.state {
        case .began, .changed:
            pointerHovering = true
            if let remote = remotePoint(fromView: viewPoint) {
                session?.sendMouseMove(x: Int(remote.x), y: Int(remote.y))
                updateCursor(session?.cursor ?? remote, visible: true)
            }
        default:
            pointerHovering = false
            updateCursor(session?.cursor ?? .zero, visible: inputMode == .trackpad)
        }
    }

    @objc private func handleTwoFingerTap(_ gesture: UITapGestureRecognizer) {
        guard let session, gesture.state == .ended else { return }
        let viewPoint = gesture.location(in: self)
        let target = inputMode == .direct ? remotePoint(fromView: viewPoint) : session.cursor
        guard let target else { return }
        let decision = RemoteInputRouter.click(for: .twoFingerTap)
        click(at: target, button: decision.button, native: decision.native)
        let ripplePoint = inputMode == .direct ? viewPoint : imageView.convert(session.cursor, to: self)
        showRipple(at: ripplePoint)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private func sendWheelNotches(from accumulator: inout CGFloat, pixelsPerNotch: CGFloat = 20) {
        let notches = Int(accumulator / pixelsPerNotch)
        if notches != 0 {
            session?.sendWheel(notches)
            accumulator -= CGFloat(notches) * pixelsPerNotch
        }
    }

    private func click(at point: CGPoint, button: Int, native: Int) {
        // SessionClient serializes these sends so the remote always sees move, then down, then up.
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
        let ripple = UIView(frame: CGRect(x: 0, y: 0, width: 16, height: 16))
        ripple.center = point
        ripple.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.18)
        ripple.layer.borderColor = UIColor.white.withAlphaComponent(0.9).cgColor
        ripple.layer.borderWidth = 1.5
        ripple.layer.cornerRadius = 8
        ripple.isUserInteractionEnabled = false
        addSubview(ripple)
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut], animations: {
            ripple.transform = CGAffineTransform(scaleX: 2.6, y: 2.6)
            ripple.alpha = 0
        }, completion: { _ in
            ripple.removeFromSuperview()
        })
    }
}

final class PointerCursorView: UIView {
    static let size = CGSize(width: 22, height: 26)

    private let fillLayer = CAShapeLayer()
    private let strokeLayer = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        isUserInteractionEnabled = false
        backgroundColor = .clear
        isOpaque = false
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.28
        layer.shadowRadius = 1.6
        layer.shadowOffset = CGSize(width: 0.4, height: 0.8)
        layer.shouldRasterize = false

        let path = Self.pointerPath()
        fillLayer.path = path
        fillLayer.fillColor = UIColor(red: 0x11 / 255, green: 0x18 / 255, blue: 0x27 / 255, alpha: 1).cgColor
        fillLayer.strokeColor = UIColor.clear.cgColor
        strokeLayer.path = path
        strokeLayer.fillColor = UIColor.clear.cgColor
        strokeLayer.strokeColor = UIColor.white.cgColor
        strokeLayer.lineWidth = 1.75
        strokeLayer.lineJoin = .round
        strokeLayer.lineCap = .round
        layer.addSublayer(fillLayer)
        layer.addSublayer(strokeLayer)
        applyScale(traitCollection.displayScale)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func applyScale(_ scale: CGFloat) {
        let resolved = max(scale, 1)
        contentScaleFactor = resolved
        layer.contentsScale = resolved
        fillLayer.contentsScale = resolved
        strokeLayer.contentsScale = resolved
        fillLayer.shouldRasterize = false
        strokeLayer.shouldRasterize = false
        layer.shouldRasterize = false
    }

    private static func pointerPath() -> CGPath {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: 0.8, y: 0.8))
        path.addLine(to: CGPoint(x: 0.8, y: 20.4))
        path.addLine(to: CGPoint(x: 6.1, y: 15.6))
        path.addLine(to: CGPoint(x: 9.6, y: 24.4))
        path.addLine(to: CGPoint(x: 13.0, y: 23.0))
        path.addLine(to: CGPoint(x: 9.4, y: 14.2))
        path.addLine(to: CGPoint(x: 16.6, y: 14.2))
        path.close()
        return path.cgPath
    }
}

final class CanvasTouchOverlay: UIView {
    weak var container: RemoteCanvasContainer?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if container?.chromeExclusions.contains(where: { $0.contains(point) }) == true {
            return nil
        }
        return super.hitTest(point, with: event)
    }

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
