// LoopFollow
// GarageSprite.swift

import SwiftUI
import UIKit

/// The picture of the built car that the tunnel draws at the marker. It is baked once in the
/// Garage, so Home never has to run the 3D scene.
final class GarageSprite {
    static let shared = GarageSprite()
    private init() {}

    private var cachedVersion = -1
    private var cached: (image: Image, aspect: CGFloat)?

    private var fileURL: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("Horizon", isDirectory: true).appendingPathComponent("car.png")
    }

    /// The saved picture; nil when none has been baked.
    func sprite(version: Int) -> (image: Image, aspect: CGFloat)? {
        if version == cachedVersion { return cached }
        cachedVersion = version
        cached = nil
        guard let url = fileURL, let data = try? Data(contentsOf: url), let image = UIImage(data: data), image.size.height > 0 else {
            return nil
        }
        cached = (Image(uiImage: image), image.size.width / image.size.height)
        return cached
    }

    @discardableResult
    func save(_ image: UIImage) -> Bool {
        guard let url = fileURL, let data = image.pngData() else { return false }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// The picture cut down to the car. nil when it has no clear background, which would put
    /// a block on the road instead of a car.
    static func trimmed(_ image: UIImage) -> UIImage? {
        guard let source = image.cgImage else { return nil }
        let width = source.width
        let height = source.height
        if width < 8 || height < 8 { return nil }
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        let space = CGColorSpaceCreateDeviceRGB()
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        if !drawn { return nil }
        var minX = width
        var minY = height
        var maxX = -1
        var maxY = -1
        var clear = 0
        for y in 0 ..< height {
            let row = y * bytesPerRow
            for x in 0 ..< width {
                if pixels[row + x * 4 + 3] > 12 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                } else {
                    clear += 1
                }
            }
        }
        // No clear background, or nothing drawn at all.
        if clear < width * height / 10 || maxX < minX || maxY < minY { return nil }
        let rect = CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
        guard let cut = source.cropping(to: rect) else { return nil }
        return UIImage(cgImage: cut, scale: 1, orientation: .up)
    }
}
