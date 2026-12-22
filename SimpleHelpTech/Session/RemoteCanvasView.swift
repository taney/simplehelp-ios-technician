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
        return view
    }

    func updateUIView(_ uiView: RemoteCanvasContainer, context: Context) {
        uiView.session = session
        uiView.inputMode = session.inputMode
        uiView.displayScale = displayScale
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
    var displayScale: CGFloat = 2
    var inputMode: SessionInputMode = .trackpad {
        didSet { applyInputMode() }
    }
    private var lastLayoutSize: CGSize = .zero

    private let scrollView = UIScrollView()
    private let imageView = UIImageView()
    private let cursorView = UIView()
    private var displaySize: CGSize = .zero
    private var lastTrackpadPoint: CGPoint?
    private var dragActive = false
    private var wheelAccumulator: CGFloat = 0

    private lazy var oneFingerPan = UIPanGestureRecognizer(target: self, action: #selector(handleOneFingerPan(_:)))
    private lazy var tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
    private lazy var twoFingerTap = UITapGestureRecognizer(target: self, action: #selector(handleTwoFingerTap(_:)))
    private lazy var doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
    private lazy var longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
    private lazy var twoFingerPan = UIPanGestureRecognizer(target: self, action: #selector(handleTwoFingerPan(_:)))

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isMultipleTouchEnabled = true
        scrollView.delegate = self
        scrollView.minimumZoomScale = 0.2
        scrollView.maximumZoomScale = 6
        scrollView.backgroundColor = .black
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.bouncesZoom = true
        scrollView.delaysContentTouches = false
        scrollView.canCancelContentTouches = true
        scrollView.panGestureRecognizer.minimumNumberOfTouches = 2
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

        oneFingerPan.maximumNumberOfTouches = 1
        twoFingerTap.numberOfTouchesRequired = 2
        doubleTap.numberOfTapsRequired = 2
        tap.require(toFail: doubleTap)
        longPress.minimumPressDuration = 0.45
        twoFingerPan.minimumNumberOfTouches = 2
        twoFingerPan.maximumNumberOfTouches = 2

        for gesture in [oneFingerPan, twoFingerPan, tap, twoFingerTap, doubleTap, longPress] {
            gesture.delegate = self
            gesture.cancelsTouchesInView = false
            scrollView.addGestureRecognizer(gesture)
        }
        applyInputMode()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        scrollView.frame = bounds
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
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }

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

    private func applyInputMode() {
        scrollView.panGestureRecognizer.minimumNumberOfTouches = 2
        oneFingerPan.isEnabled = true
    }

    private func centerContent() {
        let offsetX = max((scrollView.bounds.width - scrollView.contentSize.width) * 0.5, 0)
        let offsetY = max((scrollView.bounds.height - scrollView.contentSize.height) * 0.5, 0)
        scrollView.contentInset = UIEdgeInsets(top: offsetY, left: offsetX, bottom: 0, right: 0)
    }

    @objc private func handleOneFingerPan(_ gesture: UIPanGestureRecognizer) {
        guard let session else { return }
        let point = gesture.location(in: self)
        switch gesture.state {
        case .began:
            lastTrackpadPoint = point
            wheelAccumulator = 0
            if inputMode == .direct {
                let remote = remotePoint(gesture)
                session.sendMouseMove(x: Int(remote.x), y: Int(remote.y))
                if dragActive {
                    session.sendMouseButton(down: true, button: SHMsg.buttonLeft, native: 0, x: Int(remote.x), y: Int(remote.y))
                }
            }
        case .changed:
            if inputMode == .direct {
                let remote = remotePoint(gesture)
                session.sendMouseMove(x: Int(remote.x), y: Int(remote.y))
                return
            }
            let previous = lastTrackpadPoint ?? point
            let dx = point.x - previous.x
            let dy = point.y - previous.y
            lastTrackpadPoint = point
            let next = CGPoint(
                x: session.cursor.x + dx / max(scrollView.zoomScale, 0.2),
                y: session.cursor.y + dy / max(scrollView.zoomScale, 0.2)
            )
            session.sendMouseMove(x: Int(next.x), y: Int(next.y))
        case .ended, .cancelled:
            if dragActive {
                let target = inputMode == .direct ? remotePoint(gesture) : session.cursor
                session.sendMouseButton(down: false, button: SHMsg.buttonLeft, native: 0, x: Int(target.x), y: Int(target.y))
                dragActive = false
            }
            lastTrackpadPoint = nil
        default:
            break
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

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard let session, gesture.state == .ended, !dragActive else { return }
        let target = inputMode == .direct ? remotePoint(gesture) : session.cursor
        click(at: target, button: SHMsg.buttonLeft, native: 0)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    @objc private func handleTwoFingerTap(_ gesture: UITapGestureRecognizer) {
        guard let session, gesture.state == .ended else { return }
        let target = inputMode == .direct ? remotePoint(gesture) : session.cursor
        click(at: target, button: SHMsg.buttonRight, native: 2)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        guard let session, gesture.state == .ended else { return }
        let target = inputMode == .direct ? remotePoint(gesture) : session.cursor
        click(at: target, button: SHMsg.buttonLeft, native: 0)
        click(at: target, button: SHMsg.buttonLeft, native: 0)
    }

    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard let session else { return }
        let target = inputMode == .direct ? remotePoint(gesture) : session.cursor
        switch gesture.state {
        case .began:
            dragActive = true
            session.sendMouseMove(x: Int(target.x), y: Int(target.y))
            session.sendMouseButton(down: true, button: SHMsg.buttonLeft, native: 0, x: Int(target.x), y: Int(target.y))
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .changed:
            session.sendMouseMove(x: Int(target.x), y: Int(target.y))
        case .ended, .cancelled:
            session.sendMouseButton(down: false, button: SHMsg.buttonLeft, native: 0, x: Int(target.x), y: Int(target.y))
            dragActive = false
        default:
            break
        }
    }

    private func click(at point: CGPoint, button: Int, native: Int) {
        session?.sendMouseMove(x: Int(point.x), y: Int(point.y))
        session?.sendMouseButton(down: true, button: button, native: native, x: Int(point.x), y: Int(point.y))
        session?.sendMouseButton(down: false, button: button, native: native, x: Int(point.x), y: Int(point.y))
    }

    private func remotePoint(_ gesture: UIGestureRecognizer) -> CGPoint {
        let point = gesture.location(in: imageView)
        return CGPoint(
            x: min(max(point.x, 0), max(displaySize.width - 1, 0)),
            y: min(max(point.y, 0), max(displaySize.height - 1, 0))
        )
    }
}
