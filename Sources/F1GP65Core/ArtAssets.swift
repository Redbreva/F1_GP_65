import Foundation
import CoreGraphics
import ImageIO

/// Premultiplied/straight RGBA image loaded from `Resources/Art/`.
public final class SpriteImage: @unchecked Sendable {
    public let width: Int
    public let height: Int
    /// Straight RGBA8 bytes (length = width * height * 4)
    public let pixels: [UInt8]

    public init(width: Int, height: Int, pixels: [UInt8]) {
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    public static func load(name: String, ext: String = "png") -> SpriteImage? {
        let url = Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Resources/Art")
            ?? Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Art")
            ?? Bundle.module.url(forResource: name, withExtension: ext)
        guard let url,
              let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil)
        else { return nil }
        let w = cg.width, h = cg.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        // Un-premultiply so straight-alpha blitting is accurate
        var i = 0
        while i < buf.count {
            let a = buf[i + 3]
            if a > 0 && a < 255 {
                let af = 255.0 / Double(a)
                buf[i]     = UInt8(min(255, Double(buf[i]) * af))
                buf[i + 1] = UInt8(min(255, Double(buf[i + 1]) * af))
                buf[i + 2] = UInt8(min(255, Double(buf[i + 2]) * af))
            }
            i += 4
        }
        return SpriteImage(width: w, height: h, pixels: buf)
    }
}

public final class ArtAssets: @unchecked Sendable {
    public static let shared = ArtAssets()

    public let carRear: [SpriteImage?]
    public let carFront: [SpriteImage?]
    public let cockpitBase: SpriteImage?
    public let cockpitWheel: SpriteImage?
    public let titleHero: SpriteImage?
    public let pitsHero: SpriteImage?

    private init() {
        carRear = (0..<6).map { SpriteImage.load(name: "car_rear_\($0)") }
        carFront = (0..<6).map { SpriteImage.load(name: "car_front_\($0)") }
        cockpitBase = SpriteImage.load(name: "cockpit_base")
        cockpitWheel = SpriteImage.load(name: "cockpit_wheel")
        titleHero = SpriteImage.load(name: "title_hero")
        pitsHero = SpriteImage.load(name: "pits_hero")
    }
}
