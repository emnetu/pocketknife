#if DEBUG
import AppKit
import CoreImage

/// Made-up material for tests and the app's own checks.
public enum Samples {
    /// Two drawn faces, softened enough that macOS takes them for real ones. Nobody is pictured.
    public static func faces() -> CGImage? {
        guard let c = CGContext(data: nil, width: 1200, height: 800, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.setFillColor(CGColor(gray: 0.8, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 1200, height: 800))
        for r in places { draw(c, r) }
        guard let sharp = c.makeImage() else { return nil }
        let picture = CIImage(cgImage: sharp)
        return CIContext().createCGImage(picture.clampedToExtent().applyingGaussianBlur(sigma: 5).cropped(to: picture.extent), from: picture.extent)
    }
    public static let places = [CGRect(x: 200, y: 250, width: 260, height: 340), CGRect(x: 750, y: 300, width: 200, height: 260)]

    private static func draw(_ c: CGContext, _ r: CGRect) {
        let skin = CGColor(srgbRed: 0.87, green: 0.68, blue: 0.56, alpha: 1), dark = CGColor(srgbRed: 0.22, green: 0.14, blue: 0.1, alpha: 1), shade = CGColor(srgbRed: 0.72, green: 0.52, blue: 0.42, alpha: 1), white = CGColor(gray: 1, alpha: 1), lips = CGColor(srgbRed: 0.7, green: 0.3, blue: 0.3, alpha: 1)
        func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: CGColor) {
            c.setFillColor(color); c.fillEllipse(in: CGRect(x: r.minX + x * r.width, y: r.minY + y * r.height, width: w * r.width, height: h * r.height))
        }
        oval(0.02, 0.12, 0.96, 0.95, dark); oval(0.36, -0.12, 0.28, 0.3, shade); oval(0.1, 0.02, 0.8, 0.92, skin)
        oval(0.12, 0.72, 0.76, 0.3, dark); oval(0.2, 0.62, 0.6, 0.24, skin)
        for x in [0.22, 0.58] as [CGFloat] { oval(x, 0.6, 0.2, 0.045, dark); oval(x + 0.01, 0.49, 0.18, 0.085, white); oval(x + 0.06, 0.49, 0.075, 0.085, dark) }
        oval(0.44, 0.33, 0.12, 0.2, shade); oval(0.45, 0.36, 0.09, 0.2, skin); oval(0.45, 0.33, 0.035, 0.025, dark); oval(0.52, 0.33, 0.035, 0.025, dark)
        oval(0.33, 0.18, 0.34, 0.085, lips); oval(0.35, 0.22, 0.3, 0.02, dark)
    }
}
#endif
