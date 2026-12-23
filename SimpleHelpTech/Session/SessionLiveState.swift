import Combine
import UIKit

@MainActor
final class SessionLiveState: ObservableObject {
    @Published var framebufferImage: UIImage?
    @Published var cursor = CGPoint(x: 40, y: 40)
    @Published var performance = SessionPerformance()

    func noteFrame() {
        performance.noteFrame()
    }

    func noteInput() {
        performance.noteInput()
    }
}
