import Foundation
import UIKit
import CoreGraphics

final class Framebuffer {
    private(set) var width: Int = 0
    private(set) var height: Int = 0
    private var context: CGContext?
    private(set) var image: CGImage?

    func resize(width: Int, height: Int) {
        let w = max(width, 1)
        let h = max(height, 1)
        guard w != self.width || h != self.height || context == nil else { return }
        self.width = w
        self.height = h
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        context = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        context?.setFillColor(UIColor.black.cgColor)
        context?.fill(CGRect(x: 0, y: 0, width: w, height: h))
        image = context?.makeImage()
    }

    func draw(tile: ScreenTile, display: RemoteDisplay, scaleFactor: CGFloat? = nil) {
        guard let context else { return }
        guard let image = UIImage(data: tile.pngData)?.cgImage else { return }
        let scale = max(scaleFactor ?? display.scaleFactor, 0.01)
        let destWidth = CGFloat(image.width) / scale
        let destHeight = CGFloat(image.height) / scale
        let destX = CGFloat(tile.x - display.logicalBounds.x)
        // CGContext origin is bottom-left; remote tiles use top-left.
        let destY = CGFloat(height) - CGFloat(tile.y - display.logicalBounds.y) - destHeight
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: destX, y: destY, width: destWidth, height: destHeight))
        self.image = context.makeImage()
    }
}
