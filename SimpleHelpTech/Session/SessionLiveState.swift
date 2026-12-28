import Combine
import UIKit

@MainActor
final class SessionLiveState: ObservableObject {
    @Published var framebufferImage: UIImage?
    @Published var cursor = CGPoint(x: 40, y: 40)
    @Published var performance = SessionPerformance()
    private var pendingInputAt: Date?

    func noteFrame() {
        if let pendingInputAt {
            performance.noteInput(at: pendingInputAt)
            self.pendingInputAt = nil
        }
        performance.noteFrame()
    }

    func noteInput() {
        pendingInputAt = Date()
    }
}
