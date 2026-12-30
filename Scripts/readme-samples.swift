// Draws the made-up files in the README pictures. Nothing here comes from a real Mac. Run by readme-pictures.sh.
import AppKit
struct R: RandomNumberGenerator { var s: UInt64; mutating func next() -> UInt64 { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s } }
func c(_ h: Int, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a) }
func paint(_ name: String, _ w: Int, _ h: Int, _ type: NSBitmapImageRep.FileType, _ draw: (CGContext, CGFloat, CGFloat, inout R) -> Void) {
    let x = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    var r = R(s: 88172645463325252 &+ UInt64(w * h)); draw(x, CGFloat(w), CGFloat(h), &r)
    // A little grain, so files weigh what photos weigh.
    let d = x.data!.assumingMemoryBound(to: UInt8.self), n = x.bytesPerRow * h
    for i in stride(from: 0, to: n, by: 4) { let g = Int(r.next() % 9) - 4; for k in 0..<3 { d[i + k] = UInt8(max(0, min(255, Int(d[i + k]) + g))) } }
    let rep = NSBitmapImageRep(cgImage: x.makeImage()!)
    try! rep.representation(using: type, properties: [.compressionFactor: 0.93])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(name))
}
func sky(_ x: CGContext, _ w: CGFloat, _ h: CGFloat, _ stops: [(CGFloat, Int)]) { x.drawLinearGradient(CGGradient(colorsSpace: nil, colors: stops.map { c($0.1) } as CFArray, locations: stops.map(\.0))!, start: .zero, end: .init(x: 0, y: h), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]) }
func glow(_ x: CGContext, _ p: CGPoint, _ rad: CGFloat, _ col: Int, _ a: CGFloat) { x.drawRadialGradient(CGGradient(colorsSpace: nil, colors: [c(col, a), c(col, 0)] as CFArray, locations: [0, 1])!, startCenter: p, startRadius: 0, endCenter: p, endRadius: rad, options: []) }
func ridge(_ x: CGContext, _ w: CGFloat, _ base: CGFloat, _ amp: CGFloat, _ seed: CGFloat, _ top: Int, _ low: Int, rough: CGFloat = 0.12) {
    let p = CGMutablePath(); p.move(to: .zero); var i: CGFloat = 0; var high: CGFloat = 0
    while i <= w { let t = i / w * 6.28; let y = base + amp * (0.6 * sin(t * 0.9 + seed) + 0.3 * sin(t * 2.3 + seed * 2.1) + rough * sin(t * 7.1 + seed * 3.7) + rough * 0.4 * sin(t * 19 + seed)); high = max(high, y); p.addLine(to: .init(x: i, y: y)); i += 3 }
    p.addLine(to: .init(x: w, y: 0)); p.closeSubpath()
    x.saveGState(); x.addPath(p); x.clip(); x.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [c(top), c(low)] as CFArray, locations: [0, 1])!, start: .init(x: 0, y: high), end: .init(x: 0, y: max(0, base - amp * 2.4)), options: [.drawsAfterEndLocation]); x.restoreGState()
}
func tree(_ x: CGContext, _ px: CGFloat, _ py: CGFloat, _ s: CGFloat, _ col: Int) { x.setFillColor(c(col)); for k in 0..<4 { let y = py + s * CGFloat(k) * 0.22, half = s * (0.26 - CGFloat(k) * 0.05); x.move(to: .init(x: px - half, y: y)); x.addLine(to: .init(x: px + half, y: y)); x.addLine(to: .init(x: px, y: y + s * 0.42)); x.fillPath() }; x.fill(.init(x: px - s * 0.02, y: py - s * 0.12, width: s * 0.04, height: s * 0.14)) }

paint("Hills at dusk.png", 2400, 1350, .png) { x, w, h, r in
    sky(x, w, h, [(0.35, 0xFFD9A0), (0.52, 0xFF9E7A), (0.7, 0xC76B98), (1, 0x3B3F86)])
    let sun = CGPoint(x: w * 0.66, y: h * 0.56); glow(x, sun, h * 0.75, 0xFFE9B0, 0.85); x.setFillColor(c(0xFFF6DC)); x.fillEllipse(in: .init(x: sun.x - 62, y: sun.y - 62, width: 124, height: 124))
    ridge(x, w, h * 0.50, h * 0.07, 0.4, 0xB9789F, 0xF0A48C); ridge(x, w, h * 0.42, h * 0.08, 2.0, 0x84588F, 0xC97F8F); ridge(x, w, h * 0.32, h * 0.09, 3.6, 0x4F3F79, 0x86578A)
    ridge(x, w, h * 0.21, h * 0.07, 5.1, 0x2D2C5C, 0x4B3C72)
    for _ in 0..<170 { let px = CGFloat.random(in: 0...w, using: &r), y = h * 0.21 + h * 0.07 * (0.6 * sin(px / w * 6.28 * 0.9 + 5.1) + 0.3 * sin(px / w * 6.28 * 2.3 + 10.7)); tree(x, px, y - .random(in: 20...150, using: &r), .random(in: 60...130, using: &r), 0x1F2149) }
}
paint("IMG_2041.png", 3000, 3000, .png) { x, w, h, r in   // a lake with a boat
    sky(x, w, h, [(0.45, 0xDDF3F2), (0.75, 0x8CCBE0), (1, 0x3E8FC4)])
    for (a, b, k) in [(0.28, 0.80, 1.0), (0.72, 0.86, 1.3)] as [(CGFloat, CGFloat, CGFloat)] { x.setFillColor(c(0xFFFFFF, 0.85)); for i in 0..<6 { x.fillEllipse(in: .init(x: w * a + CGFloat(i) * 95 * k, y: h * b + sin(CGFloat(i) * 1.3) * 42, width: 260 * k, height: 130 * k)) } }
    ridge(x, w, h * 0.56, h * 0.10, 1.1, 0x5E93A6, 0x9CC7C8, rough: 0.2); ridge(x, w, h * 0.49, h * 0.05, 3.0, 0x2F7363, 0x5AA38A)
    x.saveGState(); x.clip(to: .init(x: 0, y: 0, width: w, height: h * 0.45)); sky(x, w, h * 0.45, [(0, 0x0E5B78), (1, 0x6FC1C6)]); x.setFillColor(c(0xFFFFFF, 0.22)); for _ in 0..<420 { let y = CGFloat.random(in: 0...h * 0.44, using: &r), k = 1.2 - y / (h * 0.45); x.fillEllipse(in: .init(x: .random(in: -100...w, using: &r), y: y, width: 260 * k + 30, height: 9 * k + 2)) }; x.restoreGState()
    let bx = w * 0.56, by = h * 0.24; x.setFillColor(c(0x0A3F57, 0.35)); x.fillEllipse(in: .init(x: bx - 330, y: by - 70, width: 660, height: 90))
    x.setFillColor(c(0xD94B3D)); x.move(to: .init(x: bx - 310, y: by + 90)); x.addLine(to: .init(x: bx + 330, y: by + 90)); x.addQuadCurve(to: .init(x: bx - 210, y: by - 40), control: .init(x: bx + 190, y: by - 50)); x.closePath(); x.fillPath()
    x.setFillColor(c(0x5B3A29)); x.fill(.init(x: bx - 8, y: by + 80, width: 16, height: 800)); x.setFillColor(c(0xFFFDF5)); x.move(to: .init(x: bx + 22, y: by + 130)); x.addLine(to: .init(x: bx + 22, y: by + 860)); x.addQuadCurve(to: .init(x: bx + 370, y: by + 130), control: .init(x: bx + 330, y: by + 420)); x.fillPath()
    x.setFillColor(c(0xFFD166)); x.move(to: .init(x: bx - 22, y: by + 130)); x.addLine(to: .init(x: bx - 22, y: by + 760)); x.addQuadCurve(to: .init(x: bx - 280, y: by + 130), control: .init(x: bx - 230, y: by + 380)); x.fillPath()
}
paint("IMG_2042.png", 1600, 1600, .png) { x, w, h, r in   // lemons on blue
    sky(x, w, h, [(0, 0x2F6FB5), (1, 0x5FA4DD)])
    for (px, py, turn, cut) in [(0.32, 0.66, 0.5, false), (0.68, 0.62, -0.4, true), (0.45, 0.30, 0.1, true), (0.80, 0.26, 0.9, false), (0.13, 0.27, -0.8, false)] as [(CGFloat, CGFloat, CGFloat, Bool)] {
        x.saveGState(); x.translateBy(x: w * px, y: h * py); x.rotate(by: turn); x.setFillColor(c(0x1D4A80, 0.45)); x.fillEllipse(in: .init(x: -230, y: -260, width: 500, height: 400))
        if cut { x.setFillColor(c(0xF6C516)); x.fillEllipse(in: .init(x: -230, y: -230, width: 460, height: 460)); x.setFillColor(c(0xFFFBE3)); x.fillEllipse(in: .init(x: -208, y: -208, width: 416, height: 416)); x.setFillColor(c(0xFFE36B)); for k in 0..<9 { let a = CGFloat(k) * 6.283 / 9; x.move(to: .init(x: cos(a + 0.35) * 20, y: sin(a + 0.35) * 20)); x.addArc(center: .zero, radius: 184, startAngle: a + 0.06, endAngle: a + 0.64, clockwise: false); x.closePath(); x.fillPath() } }
        else { x.setFillColor(c(0xF9CF2A)); x.fillEllipse(in: .init(x: -260, y: -190, width: 520, height: 380)); x.fillEllipse(in: .init(x: 215, y: -45, width: 90, height: 90)); x.fillEllipse(in: .init(x: -300, y: -40, width: 80, height: 80)); glow(x, .init(x: -70, y: 80), 210, 0xFFF6B8, 0.8) }
        x.restoreGState() }
}
paint("Desert road.jpg", 3600, 2400, .jpeg) { x, w, h, r in
    sky(x, w, h, [(0.42, 0xFFE7C2), (0.7, 0x9AD0E0), (1, 0x3C86B8)]); ridge(x, w, h * 0.47, h * 0.06, 2.4, 0xB5654A, 0xE0A17B, rough: 0.3); ridge(x, w, h * 0.38, h * 0.03, 0.8, 0xD98A54, 0xF0BD84)
    x.setFillColor(c(0x4A4652)); x.move(to: .init(x: w * 0.30, y: 0)); x.addLine(to: .init(x: w * 0.72, y: 0)); x.addLine(to: .init(x: w * 0.515, y: h * 0.385)); x.addLine(to: .init(x: w * 0.505, y: h * 0.385)); x.fillPath()
    x.setFillColor(c(0xFFD45E)); for k in 0..<7 { let a = 1 - pow(0.62, CGFloat(k)), b = 1 - pow(0.62, CGFloat(k) + 0.55), y0 = h * 0.385 * a, y1 = h * 0.385 * b, m = { (t: CGFloat) in w * (0.51 + 0 * t) }; x.move(to: .init(x: m(a) - 26 * (1 - a), y: y0)); x.addLine(to: .init(x: m(a) + 26 * (1 - a), y: y0)); x.addLine(to: .init(x: m(b) + 26 * (1 - b), y: y1)); x.addLine(to: .init(x: m(b) - 26 * (1 - b), y: y1)); x.fillPath() }
    for (px, s) in [(0.14, 1.0), (0.84, 0.7), (0.25, 0.4)] as [(CGFloat, CGFloat)] { let y = h * (0.40 - 0.24 * s); x.setStrokeColor(c(0x3E7D52)); x.setLineCap(.round); x.setLineWidth(110 * s); x.move(to: .init(x: w * px, y: y)); x.addLine(to: .init(x: w * px, y: y + 780 * s)); x.strokePath(); x.setLineWidth(76 * s); for d in [-1.0, 1.0] as [CGFloat] { x.move(to: .init(x: w * px, y: y + 330 * s + d * 60 * s)); x.addLine(to: .init(x: w * px + d * 190 * s, y: y + 330 * s + d * 60 * s)); x.addLine(to: .init(x: w * px + d * 190 * s, y: y + 590 * s + d * 60 * s)); x.strokePath() } }
}
paint("Night market.jpg", 1800, 1800, .jpeg) { x, w, h, r in
    sky(x, w, h, [(0, 0x241A3F), (1, 0x0E1030)]); for _ in 0..<70 { glow(x, .init(x: .random(in: 0...w, using: &r), y: .random(in: h * 0.3...h, using: &r)), .random(in: 30...150, using: &r), [0xFF8A5B, 0xFFD166, 0xEF476F, 0x7BDFF2][Int.random(in: 0...3, using: &r)], .random(in: 0.25...0.7, using: &r)) }
    for i in 0..<5 { let px = w * (0.1 + 0.2 * CGFloat(i)), y = h * 0.62 + sin(CGFloat(i) * 1.7) * 90; glow(x, .init(x: px, y: y), 330, 0xFFB25E, 0.55); x.setFillColor(c(i % 2 == 0 ? 0xF25C3B : 0xFFB43A)); x.fillEllipse(in: .init(x: px - 118, y: y - 100, width: 236, height: 200)); x.setFillColor(c(0x5A2432)); x.fill(.init(x: px - 46, y: y + 88, width: 92, height: 20)); x.fill(.init(x: px - 46, y: y - 108, width: 92, height: 20)); x.setStrokeColor(c(0x7A2B2B, 0.4)); x.setLineWidth(6); for k in [-0.5, 0, 0.5] as [CGFloat] { x.strokeEllipse(in: .init(x: px - 118 * abs(k) - 2, y: y - 98, width: 236 * abs(k) + 4, height: 196)) } }
}

// MARK: Paper and slides

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
func words(_ t: String, _ x: Double, _ y: Double, _ size: Double, _ w: NSFont.Weight = .regular, _ color: NSColor = .black, width: Double = 467, right: Bool = false) {
    let p = NSMutableParagraphStyle(); p.lineSpacing = size * 0.38; p.alignment = right ? .right : .left
    NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: size, weight: w), .foregroundColor: color, .paragraphStyle: p]).draw(with: CGRect(x: x, y: y - 400, width: width, height: 400), options: .usesLineFragmentOrigin)
}
func picture(_ name: String, _ w: Int, _ h: Int, _ draw: () -> Void) {
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r); draw(); NSGraphicsContext.current?.flushGraphics()
    try! r.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
}
func tint(_ h: Int) -> NSColor { NSColor(cgColor: c(h))! }

var page = CGRect(x: 0, y: 0, width: 595, height: 842)
let pdf = CGContext(folder.appendingPathComponent("Lease 2026.pdf") as CFURL, mediaBox: &page, nil)!
NSGraphicsContext.current = NSGraphicsContext(cgContext: pdf, flipped: false)
func section(_ title: String, _ text: String, _ y: Double) { words(title, 64, y, 15, .bold); words(text, 64, y - 22, 13) }
pdf.beginPDFPage(nil)
words("Lease Agreement", 64, 780, 30, .bold); words("Harbour Street 12, Apartment 4", 64, 738, 14, .medium, .darkGray); NSColor.systemIndigo.setFill(); NSBezierPath(rect: .init(x: 64, y: 704, width: 467, height: 3)).fill()
section("Tenant", "Ana Lind\nana.lind@example.com\n(555) 010-4477", 680)
section("Rent and deposit", "Rent is $1,450 a month, due on the first. The deposit of $2,900 is held until the lease ends and is returned within 30 days if the apartment is left clean.", 578)
section("Dates", "The lease runs from 1 January 2026 to 31 December 2026. Either side may end it with 60 days’ written notice.", 476)
section("House rules", "Up to two cats are welcome. No smoking indoors. Bikes go in the shared room on the ground floor. Heating and water are included. Electricity is not.", 392)
pdf.endPDFPage(); pdf.beginPDFPage(nil)
section("Repairs", "Write to office@harbourhomes.example or call (555) 010-2200. Urgent repairs are looked at the same day.", 780)
section("Second contact", "Erik Lind\nerik.lind@example.com", 680)
pdf.endPDFPage(); pdf.closePDF()

picture("slide.png", 1280, 720) {
    tint(0x1F2145).setFill(); NSBezierPath(rect: .init(x: 0, y: 0, width: 1280, height: 720)).fill(); tint(0xFF9E59).setFill(); NSBezierPath(ovalIn: .init(x: 850, y: -120, width: 620, height: 620)).fill()
    words("Small tools,\nbig days", 90, 560, 104, .bold, .white, width: 900); words("Ana Lind, Makers Meetup", 96, 225, 34, .medium, NSColor.white.withAlphaComponent(0.7), width: 900)
}
picture("pass.png", 1400, 836) {
    tint(0xDCE7F7).setFill(); NSBezierPath(rect: .init(x: 0, y: 0, width: 1400, height: 836)).fill()
    NSColor.white.setFill(); NSBezierPath(roundedRect: .init(x: 200, y: 128, width: 1000, height: 580), xRadius: 30, yRadius: 30).fill()
    NSGraphicsContext.saveGraphicsState(); NSBezierPath(roundedRect: .init(x: 200, y: 128, width: 1000, height: 580), xRadius: 30, yRadius: 30).addClip(); tint(0x1E3168).setFill(); NSBezierPath(rect: .init(x: 200, y: 604, width: 1000, height: 104)).fill(); NSGraphicsContext.restoreGraphicsState()
    words("Northwind Air", 236, 675, 30, .bold, .white); words("Boarding pass", 764, 670, 24, .medium, .white, width: 400, right: true)
    words("LIS", 240, 560, 86, .bold); words("CPH", 760, 560, 86, .bold, .black, width: 400, right: true); words("Lisbon", 242, 454, 20, .medium); words("Copenhagen", 760, 454, 20, .medium, .black, width: 400, right: true)
    if let plane = NSImage(systemSymbolName: "airplane", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 54, weight: .regular).applying(.init(paletteColors: [tint(0xEE7650)]))) { plane.draw(in: .init(x: 670, y: 470, width: 62, height: 58)) }
    for (i, (label, value)) in [("Passenger", "Ana Lind"), ("Flight", "NW 482"), ("Gate", "B14"), ("Seat", "12A")].enumerated() { let x = 242 + Double(i) * 233; words(label, x, 390, 20, .medium, .gray, width: 220); words(value, x, 360, 32, .bold, .black, width: 220) }
    var r = R(s: 991), x = 300.0; NSColor.black.setFill(); while x < 1100 { let w = Double.random(in: 2...9, using: &r); NSBezierPath(rect: .init(x: x, y: 168, width: w, height: 116)).fill(); x += w + .random(in: 2...8, using: &r) }
}
