import Foundation
import UIKit
import CoreGraphics
import ImageIO

final class Framebuffer {
    private(set) var width: Int = 0
    private(set) var height: Int = 0
    private var context: CGContext?
    private var cachedImage: CGImage?
    private var imageDirty = true

    var image: CGImage? {
        snapshot()
    }

    func resize(width: Int, height: Int, clear: Bool = false) {
        let w = max(width, 1)
        let h = max(height, 1)
        let sizeChanged = w != self.width || h != self.height || context == nil
        guard sizeChanged || clear else { return }
        self.width = w
        self.height = h
        if sizeChanged {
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
        }
        clearCanvas()
    }

    func clearCanvas() {
        guard let context else { return }
        context.setFillColor(UIColor.black.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        cachedImage = nil
        imageDirty = true
    }

    @discardableResult
    func draw(tile: ScreenTile, display: RemoteDisplay, scaleFactor: CGFloat? = nil, coordinatesAreLocal: Bool = false) -> Bool {
        guard let context else { return false }
        guard let image = Self.decodePNG(tile.pngData) else { return false }
        let scale = max(scaleFactor ?? display.scaleFactor, 0.01)
        let destWidth = CGFloat(image.width) / scale
        let destHeight = CGFloat(image.height) / scale
        let placed: (x: Int, y: Int)
        if coordinatesAreLocal {
            placed = (tile.x, tile.y)
        } else if let origin = DisplayGeometry.canvasOrigin(
            tileX: tile.x,
            tileY: tile.y,
            tileWidth: Int(destWidth.rounded()),
            tileHeight: Int(destHeight.rounded()),
            display: display
        ) {
            placed = origin
        } else {
            return false
        }
        let destX = CGFloat(placed.x)
        // CGContext origin is bottom-left; remote tiles use top-left.
        let destY = CGFloat(height) - CGFloat(placed.y) - destHeight
        let tileRect = CGRect(x: destX, y: destY, width: destWidth, height: destHeight)
        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        guard tileRect.intersects(canvas) else { return false }
        context.interpolationQuality = .none
        context.draw(image, in: tileRect)
        cachedImage = nil
        imageDirty = true
        return true
    }

    @discardableResult
    func snapshot() -> CGImage? {
        if imageDirty {
            cachedImage = context?.makeImage()
            imageDirty = false
        }
        return cachedImage
    }

    private static func decodePNG(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
    }
}
