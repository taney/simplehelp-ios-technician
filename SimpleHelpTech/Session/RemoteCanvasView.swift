import SwiftUI
import UIKit

struct RemoteCanvasView: UIViewRepresentable {
    @ObservedObject var session: SessionClient
    var fitToken: Int
    var oneToOneToken: Int

    func makeUIView(context: Context) -> RemoteCanvasContainer {
        let view = RemoteCanvasContainer()
        view.session = session
        return view
    }

    func updateUIView(_ uiView: RemoteCanvasContainer, context: Context) {
        uiView.session = session
        uiView.updateImage(session.framebufferImage, displaySize: session.selectedDisplay?.logicalBounds.cgSize ?? .zero)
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
    private let scrollView = UIScrollView()
    private let imageView = UIImageView()
    private let cursorView = UIView()
    private var displaySize: CGSize = .zero
    private var lastTrackpadPoint: CGPoint?
    private var trackpadMoved = false
    private var dragArmed = false
    private var lastTapTime: TimeInterval = 0
    private var wheelAccumulator: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        scrollView.delegate = self
        scrollView.minimumZoomScale = 0.2
        scrollView.maximumZoomScale = 6
        scrollView.backgroundColor = .black
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.bouncesZoom = true
        addSubview(scrollView)

        imageView.contentMode = .scaleToFill
        imageView.isUserInteractionEnabled = true
        imageView.layer.magnificationFilter = .nearest
        scrollView.addSubview(imageView)

        cursorView.backgroundColor = .clear
        cursorView.isUserInteractionEnabled = false
        let pointer = UIImageView(image: UIImage(systemName: "cursorarrow.fill"))
        pointer.tintColor = .white
        pointer.frame = CGRect(x: 0, y: 0, width: 18, height: 22)
        cursorView.addSubview(pointer)
        imageView.addSubview(cursorView)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)

        isMultipleTouchEnabled = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        scrollView.frame = bounds
        if displaySize != .zero, imageView.bounds.size != displaySize {
            imageView.frame = CGRect(origin: .zero, size: displaySize)
            scrollView.contentSize = displaySize
            zoomToFit()
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    func updateImage(_ image: UIImage?, displaySize: CGSize) {
        imageView.image = image
        if displaySize != .zero, displaySize != self.displaySize {
            self.displaySize = displaySize
            imageView.frame = CGRect(origin: .zero, size: displaySize)
            scrollView.contentSize = displaySize
            zoomToFit()
        }
    }

    func updateCursor(_ point: CGPoint, visible: Bool) {
        cursorView.isHidden = !visible
        cursorView.frame = CGRect(x: point.x, y: point.y, width: 18, height: 22)
    }

    func zoomToFit() {
        guard displaySize.width > 0, displaySize.height > 0, bounds.width > 0, bounds.height > 0 else { return }
        let scale = min(bounds.width / displaySize.width, bounds.height / displaySize.height)
        scrollView.minimumZoomScale = min(scale, 1) * 0.5
        scrollView.setZoomScale(scale, animated: false)
        centerContent()
    }

    func zoomToOneToOne() {
        scrollView.setZoomScale(1, animated: true)
        centerContent()
    }

    private func centerContent() {
        let offsetX = max((scrollView.bounds.width - scrollView.contentSize.width) * 0.5, 0)
        let offsetY = max((scrollView.bounds.height - scrollView.contentSize.height) * 0.5, 0)
        scrollView.contentInset = UIEdgeInsets(top: offsetY, left: offsetX, bottom: 0, right: 0)
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        if abs(scrollView.zoomScale - 1) < 0.05 {
            zoomToFit()
        } else {
            zoomToOneToOne()
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let session else { return }
        let all = activeTouches(event)
        if session.inputMode == .direct, let touch = touches.first {
            let point = remotePoint(touch)
            session.sendMouseMove(x: Int(point.x), y: Int(point.y))
            session.sendMouseButton(down: true, button: SHMsg.buttonLeft, native: 0, x: Int(point.x), y: Int(point.y))
            return
        }
        lastTrackpadPoint = touches.first?.location(in: self)
        trackpadMoved = false
        wheelAccumulator = 0
        if all.count == 1, let touch = touches.first, touch.timestamp - lastTapTime < 0.32 {
            dragArmed = true
            let cursor = session.cursor
            session.sendMouseButton(down: true, button: SHMsg.buttonLeft, native: 0, x: Int(cursor.x), y: Int(cursor.y))
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let session, let touch = touches.first else { return }
        if session.inputMode == .direct {
            let point = remotePoint(touch)
            session.sendMouseMove(x: Int(point.x), y: Int(point.y))
            return
        }
        let all = activeTouches(event)
        let point = touch.location(in: self)
        let previous = lastTrackpadPoint ?? point
        let dx = point.x - previous.x
        let dy = point.y - previous.y
        lastTrackpadPoint = point
        if hypot(dx, dy) > 2 { trackpadMoved = true }
        if all.count >= 2 {
            wheelAccumulator += dy
            let notches = Int(wheelAccumulator / 20)
            if notches != 0 {
                session.sendWheel(notches)
                wheelAccumulator -= CGFloat(notches) * 20
            }
        } else {
            let next = CGPoint(x: session.cursor.x + dx / max(scrollView.zoomScale, 0.2),
                               y: session.cursor.y + dy / max(scrollView.zoomScale, 0.2))
            session.sendMouseMove(x: Int(next.x), y: Int(next.y))
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let session else { return }
        let remaining = activeTouches(event)
        if session.inputMode == .direct, let touch = touches.first {
            let point = remotePoint(touch)
            session.sendMouseButton(down: false, button: SHMsg.buttonLeft, native: 0, x: Int(point.x), y: Int(point.y))
            return
        }
        if remaining.isEmpty {
            if dragArmed {
                let cursor = session.cursor
                session.sendMouseButton(down: false, button: SHMsg.buttonLeft, native: 0, x: Int(cursor.x), y: Int(cursor.y))
                dragArmed = false
            } else if !trackpadMoved {
                let cursor = session.cursor
                let twoFinger = (touches.count >= 2) || ((event?.allTouches?.count ?? 1) >= 2)
                if twoFinger {
                    session.sendMouseButton(down: true, button: SHMsg.buttonRight, native: 2, x: Int(cursor.x), y: Int(cursor.y))
                    session.sendMouseButton(down: false, button: SHMsg.buttonRight, native: 2, x: Int(cursor.x), y: Int(cursor.y))
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                } else {
                    session.sendMouseButton(down: true, button: SHMsg.buttonLeft, native: 0, x: Int(cursor.x), y: Int(cursor.y))
                    session.sendMouseButton(down: false, button: SHMsg.buttonLeft, native: 0, x: Int(cursor.x), y: Int(cursor.y))
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    lastTapTime = touches.first?.timestamp ?? 0
                }
            }
        }
    }

    private func remotePoint(_ touch: UITouch) -> CGPoint {
        let point = touch.location(in: imageView)
        return CGPoint(x: min(max(point.x, 0), displaySize.width), y: min(max(point.y, 0), displaySize.height))
    }

    private func activeTouches(_ event: UIEvent?) -> [UITouch] {
        (event?.allTouches ?? []).filter { $0.phase != .ended && $0.phase != .cancelled }
    }
}
