import SwiftUI
import UIKit

struct TrackpadOverlay: UIViewRepresentable {
    var onMove: (CGSize) -> Void
    var onTap: () -> Void
    var onDoubleTap: () -> Void
    var onRightClick: () -> Void
    var onScroll: (Int) -> Void

    func makeUIView(context: Context) -> TrackpadView {
        let view = TrackpadView()
        view.onMove = onMove
        view.onTap = onTap
        view.onDoubleTap = onDoubleTap
        view.onRightClick = onRightClick
        view.onScroll = onScroll
        return view
    }

    func updateUIView(_ uiView: TrackpadView, context: Context) {
        uiView.onMove = onMove
        uiView.onTap = onTap
        uiView.onDoubleTap = onDoubleTap
        uiView.onRightClick = onRightClick
        uiView.onScroll = onScroll
    }
}

final class TrackpadView: UIView {
    var onMove: ((CGSize) -> Void)?
    var onTap: (() -> Void)?
    var onDoubleTap: (() -> Void)?
    var onRightClick: (() -> Void)?
    var onScroll: ((Int) -> Void)?

    private var startPoint: CGPoint = .zero
    private var lastPoint: CGPoint = .zero
    private var startTime: TimeInterval = 0
    private var moved = false
    private var fingerCount = 0
    private var lastTapTime: TimeInterval = 0
    private var scrollAccumulator: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = UIColor.black.withAlphaComponent(0.18)
        let label = UILabel()
        label.text = "Trackpad  ·  drag to move  ·  tap to click  ·  two-finger tap for right click"
        label.textColor = UIColor.white.withAlphaComponent(0.7)
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textAlignment = .center
        label.numberOfLines = 2
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            label.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -12)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        let all = event?.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled } ?? []
        fingerCount = max(fingerCount, all.count)
        if let touch = touches.first {
            startPoint = touch.location(in: self)
            lastPoint = startPoint
            startTime = touch.timestamp
            moved = false
            scrollAccumulator = 0
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        let point = touch.location(in: self)
        let delta = CGSize(width: point.x - lastPoint.x, height: point.y - lastPoint.y)
        lastPoint = point
        if hypot(point.x - startPoint.x, point.y - startPoint.y) > 8 {
            moved = true
        }
        if fingerCount >= 2 {
            scrollAccumulator += delta.height
            let notches = Int(scrollAccumulator / 18)
            if notches != 0 {
                onScroll?(notches)
                scrollAccumulator -= CGFloat(notches) * 18
            }
        } else if moved {
            onMove?(delta)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        let remaining = event?.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled } ?? []
        if remaining.isEmpty {
            let duration = (touches.first?.timestamp ?? startTime) - startTime
            if !moved && duration < 0.35 {
                if fingerCount >= 2 {
                    onRightClick?()
                } else {
                    let now = touches.first?.timestamp ?? 0
                    if now - lastTapTime < 0.32 {
                        onDoubleTap?()
                        lastTapTime = 0
                    } else {
                        onTap?()
                        lastTapTime = now
                    }
                }
            }
            fingerCount = 0
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        fingerCount = 0
        moved = false
    }
}
