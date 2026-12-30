import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// Lays out one frame. The same code draws the preview, the export and the tests.
public final class Stage: @unchecked Sendable {
    public let canvas: CGSize
    let edit: Edit, motion: Motion
    let card: CGRect
    private let backdrop: CIImage, shadow: CIImage?, arrow: CIImage, arrowTip: CGPoint, pointSize: Double

    public init(info: Recording.Info, log: PointerLog, edit: Edit, longSide: Double = 1920) {
        self.edit = edit
        motion = Motion(log: log, zooms: edit.zooms, length: info.length)
        let picture = CGSize(width: info.width, height: info.height), ratio = picture.width / picture.height
        let shape: Double
        switch edit.shape {
        case .original: shape = ratio
        case .wide: shape = 16.0 / 9
        case .square: shape = 1
        case .tall: shape = 9.0 / 16
        }
        // Encoders want even sizes.
        func even(_ v: Double) -> Double { (v / 2).rounded() * 2 }
        let canvas = shape >= 1 ? CGSize(width: even(longSide), height: even(longSide / shape)) : CGSize(width: even(longSide * shape), height: even(longSide))
        self.canvas = canvas
        let margin = edit.backdrop == .none ? 0 : min(canvas.width, canvas.height) * edit.padding
        let room = CGRect(origin: .zero, size: canvas).insetBy(dx: margin, dy: margin)
        let fit = min(room.width / picture.width, room.height / picture.height)
        card = CGRect(x: canvas.width / 2 - picture.width * fit / 2, y: canvas.height / 2 - picture.height * fit / 2, width: picture.width * fit, height: picture.height * fit)
        pointSize = card.width / (Double(info.width) / info.scale)
        backdrop = Self.backdrop(edit.backdrop, canvas)
        shadow = edit.backdrop == .none ? nil : Self.shadow(card.size, radius: edit.corners * canvas.width)
        (arrow, arrowTip) = Self.pointer()
    }

    /// Where the whole recorded picture sits right now, with the origin at the bottom left as Core Image has it.
    func frame(at t: Double) -> CGRect {
        let view = motion.view(at: t), w = card.width * view.zoom, h = card.height * view.zoom
        return CGRect(x: card.minX - view.x * (w - card.width), y: card.minY - (1 - view.y) * (h - card.height), width: w, height: h)
    }

    public func draw(screen: CIImage, camera: CIImage?, at t: Double) -> CIImage {
        let whole = CGRect(origin: .zero, size: canvas), frame = frame(at: t), zoom = frame.width / card.width
        var result = backdrop
        if let shadow { result = shadow.transformed(by: .init(scaleX: zoom, y: zoom)).transformed(by: .init(translationX: frame.minX - Self.shadowRoom * zoom, y: frame.minY - Self.shadowRoom * zoom)).composited(over: result) }
        let picture = screen.transformed(by: .init(translationX: -screen.extent.minX, y: -screen.extent.minY)).samplingLinear()
            .transformed(by: .init(scaleX: frame.width / screen.extent.width, y: frame.height / screen.extent.height)).transformed(by: .init(translationX: frame.minX, y: frame.minY))
        let radius = edit.backdrop == .none ? 0 : edit.corners * canvas.width * zoom
        result = (radius > 0 ? Self.clip(picture, to: frame, radius: radius) : picture).composited(over: result)

        let p = motion.pointer(at: t), size = edit.pointerSize * pointSize * zoom
        if (-0.02...1.02).contains(p.x), (-0.02...1.02).contains(p.y), edit.pointerSize > 0 {
            func onCanvas(_ x: Double, _ y: Double) -> CGPoint { .init(x: frame.minX + x * frame.width, y: frame.maxY - y * frame.height) }
            var press = 1.0
            if let (progress, click) = motion.ripple(at: t) {
                press = 1 - 0.18 * sin(min(1, progress * 2.2) * .pi)
                let ring = CIFilter.radialGradient(), r = (6 + 24 * (1 - pow(1 - progress, 3))) * size, fade = pow(1 - progress, 1.5) * 0.4
                ring.center = onCanvas(click.x, click.y); ring.radius0 = Float(r); ring.radius1 = Float(r + 1.5)
                ring.color0 = CIColor(red: 0.1 * fade, green: 0.13 * fade, blue: 0.15 * fade, alpha: fade); ring.color1 = .clear
                if let ring = ring.outputImage { result = ring.cropped(to: CGRect(x: ring.extent.isInfinite ? onCanvas(click.x, click.y).x - r - 3 : 0, y: onCanvas(click.x, click.y).y - r - 3, width: 2 * r + 6, height: 2 * r + 6)).composited(over: result) }
            }
            let tip = onCanvas(p.x, p.y), s = size * press / Self.arrowScale
            result = arrow.transformed(by: .init(translationX: -arrowTip.x, y: -arrowTip.y)).transformed(by: .init(scaleX: s, y: s)).transformed(by: .init(translationX: tip.x, y: tip.y)).composited(over: result)
        }
        if let camera, edit.showCamera { result = bubble(camera, zoom: zoom).composited(over: result) }
        return result.cropped(to: whole)
    }

    func bubbleFrame(zoom: Double) -> CGRect {
        // Steps back a little while zoomed in, since that's when the screen matters most.
        let side = min(canvas.width, canvas.height) * edit.cameraSize * (1 - 0.25 * min(1, zoom - 1)), gap = min(canvas.width, canvas.height) * 0.04
        let left = edit.cameraCorner == .bottomLeft || edit.cameraCorner == .topLeft, low = edit.cameraCorner == .bottomLeft || edit.cameraCorner == .bottomRight
        return CGRect(x: left ? gap : canvas.width - gap - side, y: low ? gap : canvas.height - gap - side, width: side, height: side)
    }

    private func bubble(_ camera: CIImage, zoom: Double) -> CIImage {
        let frame = bubbleFrame(zoom: zoom), radius = edit.cameraIsRound ? frame.width / 2 : frame.width * 0.2
        let fill = max(frame.width / camera.extent.width, frame.height / camera.extent.height)
        // Mirrored, the way people are used to seeing themselves.
        let face = camera.transformed(by: .init(translationX: -camera.extent.midX, y: -camera.extent.midY)).transformed(by: .init(scaleX: -fill, y: fill)).transformed(by: .init(translationX: frame.midX, y: frame.midY)).cropped(to: frame)
        let rim = frame.insetBy(dx: -frame.width * 0.018, dy: -frame.width * 0.018)
        let edge = Self.rounded(rim, radius: radius + frame.width * 0.018, color: .white)
        return Self.clip(face, to: frame, radius: radius).composited(over: edge)
    }

    // MARK: Pieces

    private static func rounded(_ rect: CGRect, radius: Double, color: CIColor) -> CIImage {
        let shape = CIFilter.roundedRectangleGenerator()
        shape.extent = rect; shape.radius = Float(radius); shape.color = color
        return shape.outputImage ?? .empty()
    }
    private static func clip(_ image: CIImage, to rect: CGRect, radius: Double) -> CIImage {
        let blend = CIFilter.sourceInCompositing()
        blend.inputImage = image; blend.backgroundImage = rounded(rect, radius: radius, color: .white)
        return blend.outputImage ?? image
    }

    private static let shadowRoom = 80.0
    /// Drawn once and moved with the picture, instead of blurring every frame.
    private static func shadow(_ size: CGSize, radius: Double) -> CIImage? {
        let w = Int(size.width + shadowRoom * 2), h = Int(size.height + shadowRoom * 2)
        guard let context = bitmap(w, h) else { return nil }
        context.setShadow(offset: .init(width: 0, height: -14), blur: 46, color: CGColor(gray: 0, alpha: 0.42))
        context.addPath(CGPath(roundedRect: CGRect(x: shadowRoom, y: shadowRoom, width: size.width, height: size.height), cornerWidth: min(radius, size.width / 2), cornerHeight: min(radius, size.height / 2), transform: nil))
        context.setFillColor(CGColor(gray: 0, alpha: 1)); context.fillPath()
        return context.makeImage().map { CIImage(cgImage: $0) }
    }

    public static func colors(_ backdrop: Edit.Backdrop) -> (UInt32, UInt32) {
        switch backdrop {
        case .foam: (0xEEF0F0, 0xD3D9DB)
        case .night: (0x2B3135, 0x14171A)
        case .orange: (0xFF8A5C, 0xF0521F)
        case .pink: (0xF27BAA, 0xD42F76)
        case .green: (0x3CC7AA, 0x0B8A70)
        case .amber: (0xFFD067, 0xF7A400)
        case .blue: (0x6E9CFF, 0x1F5BE0)
        case .none: (0, 0)
        }
    }
    private static func backdrop(_ backdrop: Edit.Backdrop, _ size: CGSize) -> CIImage {
        func color(_ h: UInt32) -> CIColor { CIColor(red: Double(h >> 16 & 255) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255) }
        let whole = CGRect(origin: .zero, size: size), (a, b) = colors(backdrop)
        let fade = CIFilter.smoothLinearGradient()
        fade.point0 = .init(x: 0, y: size.height); fade.point1 = .init(x: size.width, y: 0); fade.color0 = color(a); fade.color1 = color(b)
        return (fade.outputImage ?? CIImage(color: color(a))).cropped(to: whole)
    }

    private static let arrowScale = 8.0
    /// Our own arrow, drawn large so it stays sharp at any zoom.
    private static func pointer() -> (CIImage, CGPoint) {
        let s = arrowScale, w = 20 * s, h = 26 * s, tip = CGPoint(x: 3 * s, y: h - 3 * s)
        guard let context = bitmap(Int(w), Int(h)) else { return (.empty(), .zero) }
        let points: [(Double, Double)] = [(0, 0), (0, 16.2), (3.9, 12.7), (6.5, 18.6), (9.2, 17.4), (6.7, 11.7), (11.7, 11.3)]
        let path = CGMutablePath()
        path.addLines(between: points.map { CGPoint(x: tip.x + $0.0 * s, y: tip.y - $0.1 * s) }); path.closeSubpath()
        context.setLineJoin(.round)
        context.saveGState(); context.setShadow(offset: .init(width: 0, height: -1.2 * s), blur: 2.4 * s, color: CGColor(gray: 0, alpha: 0.45))
        context.addPath(path); context.setStrokeColor(CGColor(gray: 1, alpha: 1)); context.setLineWidth(2.6 * s); context.strokePath(); context.restoreGState()
        context.addPath(path); context.setFillColor(CGColor(gray: 0.06, alpha: 1)); context.fillPath()
        return (context.makeImage().map { CIImage(cgImage: $0) } ?? .empty(), tip)
    }

    private static func bitmap(_ w: Int, _ h: Int) -> CGContext? {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
}
