import AppKit
import Metal
import simd

// The film itself: what is where, what moves when, and where the camera looks. Everything lands on the song's beats.

/// `demo … tall` makes the upright version, and CUT=short the 15-second one.
let tall = CommandLine.arguments.contains("tall"), short = ProcessInfo.processInfo.environment["CUT"] == "short"
/// The short cut plays parts of the long one: after each of these moments, it shows the film this much later.
let joins: [(Double, Double)] = [(B(14.65), 16 * Beat.long), (B(24), 52 * Beat.long)]
func film(_ t: Double) -> Double { short ? t + (joins.last { $0.0 <= t }?.1 ?? 0) : t }

let white = SIMD3<Float>(0.961, 0.961, 0.969), quiet = SIMD3<Float>(0.60, 0.61, 0.66)
enum Hue { static let files = SIMD3<Float>(0.23, 0.61, 1), mac = SIMD3<Float>(0.21, 0.71, 0.84), images = SIMD3<Float>(0.12, 0.72, 0.65), warm = SIMD3<Float>(1, 0.57, 0.2), lilac = SIMD3<Float>(0.52, 0.46, 1), rose = SIMD3<Float>(1, 0.35, 0.5) }

/// The Mac's own arrow, drawn large.
let arrow: (pic: MTLTexture, size: CGSize, hot: CGPoint) = {
    let c = NSCursor.arrow, i = c.image, k = 16.0, g = CGContext(data: nil, width: Int(i.size.width * k), height: Int(i.size.height * k), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    g.interpolationQuality = .high; NSGraphicsContext.current = .init(cgContext: g, flipped: false); i.draw(in: .init(x: 0, y: 0, width: i.size.width * k, height: i.size.height * k)); return (picture(g.makeImage()!), i.size, c.hotSpot)
}()

/// A filmed part of the app, hung in the space.
struct Panel {
    let take: Take; var x: Double, y: Double; let unit: Double, map: [(Double, Double)]; var radius = 14.0
    /// Where one page of the app gives way to another, and for how long the two blend.
    var soft: [(Double, Double)] = []
    /// `map` pairs moments of the film with moments of the take.
    func at(_ t: Double) -> Double { if t <= map[0].0 { return map[0].1 }; for (a, b) in zip(map, map.dropFirst()) where t < b.0 { return mix(a.1, b.1, (t - a.0) / (b.0 - a.0)) }; return map.last!.1 }
    /// A point of the window, in the space.
    func spot(_ px: Double, _ py: Double) -> CGPoint { .init(x: x + (px - take.part.midX) * unit, y: y + (py - take.part.midY) * unit) }
    /// A view that shows `across` points of the window, with this point in the middle. `up` is the same for the upright version.
    func view(_ px: Double, _ py: Double, across: Double, yaw: Double = 0, pitch: Double = 0, roll: Double = 0, up: (Double, Double, Double)? = nil) -> View {
        let see = tall ? up ?? (px, py, across * 0.62) : (px, py, across), p = spot(see.0, see.1); return View(x: p.x, y: p.y, near: (tall ? 1080 : 1920) / (see.2 * unit), yaw: yaw, pitch: pitch, roll: roll)
    }
    /// `on` is when it can be seen at all, so nothing is read that isn't needed.
    func draw(_ m: inout Moment, _ t: Double, on: ClosedRange<Double> = 0...1000, opacity: Double = 1, pointer: Double = 0, press: [Double] = []) {
        guard on.contains(t) else { return }
        // The app's picture changes once a frame, the way a screen does. The camera and the pointer are what blur.
        let w = take.part.width * unit, h = take.part.height * unit, r = radius * unit
        m.shadow(x: x, y: y + 26 * unit, width: w * 0.97, height: h * 0.97, radius: r, soft: 26 * unit, opacity: opacity)
        let now = (t * 60 + 1e-6).rounded(.down) / 60, blend = soft.first { now >= $0.0 && now < $0.0 + $0.1 }
        if let blend { m.film(take, at: at(blend.0 - 0.02), x: x, y: y, width: w, radius: r, opacity: opacity) }
        m.film(take, at: at(now), x: x, y: y, width: w, radius: r, opacity: opacity * (blend.map { inOut(part(now, $0.0 - 1 / 60, $0.0 + $0.1)) } ?? 1))
        m.box(x: x, y: y, width: w, height: h, radius: r, colour: .init(1, 1, 1, 0.13), opacity: opacity, line: 0.6 * unit)
        if pointer > 0 { let p = take.pointer(at(t)), q = spot(p.x, p.y); hand(&m, q.x, q.y, unit * 1.55, opacity: pointer, t, press) }
    }
}
/// The pointer. It dips a little on each press.
func hand(_ m: inout Moment, _ x: Double, _ y: Double, _ unit: Double, opacity: Double, _ t: Double, _ press: [Double]) {
    var k = 1.0; for p in press { k *= 1 - 0.16 * part(t, p - 0.07, p) * (1 - spring(t - p - 0.05, 0.28, 0.6)) }
    let w = arrow.size.width * unit * k, h = arrow.size.height * unit * k; m.image(arrow.pic, x: x + w / 2 - arrow.hot.x * unit * k, y: y + h / 2 - arrow.hot.y * unit * k, width: w, opacity: opacity)
}
/// A line of type that comes in a word at a time and leaves together.
func title(_ m: inout Moment, _ s: String, _ t: Double, at: Double, until: Double = .infinity, x: Double, y: Double, size: Double, weight: NSFont.Weight = .bold, colour: SIMD3<Float> = white, gap: Double = 0.075, left: Bool = false, flat: Bool = false, unit: Double = 1, away: Double = -0.5, high: Double? = -590, wrap: Double = 150, here: Bool = false) {
    guard t > at - 0.02, t < until + 0.3 else { return }
    // Upright, there's room above the app for the words, so they stay there on a few lines. A | says where a line ends.
    if tall, let high { stack(&m, s, t, at: at, until: until, x: here ? x : 0, y: here ? y : high, flat: !here, size: wrap, weight: weight, colour: colour, gap: gap); return }
    let parts = s.split(separator: " ").map(String.init), space = Type.width("a b", 100, weight) - Type.width("ab", 100, weight), sizes = parts.map { Type.width($0, 100, weight) }, all = (sizes.reduce(0, +) + space * Double(parts.count - 1)) * size / 100
    var at_ = left ? x : x - all / 2; let gone = inCubic(part(t, until, until + 0.2))
    for (i, w) in parts.enumerated() { let since = t - at - Double(i) * gap, k = spring(since, 0.42, 0.82), seen = clamp(since / 0.16), wide = sizes[i] * size / 100
        m.type(w, x: at_ + wide / 2, y: y + (1 - k) * size * 0.42 + gone * size * away, size: 100, weight: weight, colour: colour, opacity: seen * (1 - gone), blur: max(clamp(1 - since / 0.24) * 0.9, gone * 0.9), scale: size / 100 * (1 + (1 - k) * 0.05), flat: flat); at_ += wide + space * size / 100 }
}

private func stack(_ m: inout Moment, _ s: String, _ t: Double, at: Double, until: Double, x: Double, y: Double, flat: Bool, size: Double, weight: NSFont.Weight, colour: SIMD3<Float>, gap: Double) {
    var lines: [[String]] = [[]]
    for w in s.split(separator: " ").map(String.init) { if let l = lines.last, !l.isEmpty, Type.width((l + [w]).joined(separator: " "), 100, weight) * size / 100 > 960 || l.last!.hasSuffix(".") || l.last!.hasSuffix("|") { lines.append([w]) } else { lines[lines.count - 1].append(w) } }
    var n = 0; for (i, l) in lines.enumerated() { title(&m, l.joined(separator: " ").replacingOccurrences(of: "|", with: ""), t, at: at + Double(n) * gap, until: until, x: x, y: y + (Double(i) - Double(lines.count - 1) / 2) * size * 1.06, size: size, weight: weight, colour: colour, gap: gap, flat: flat, high: nil); n += l.count }
}

// MARK: Takes and places

func B(_ n: Double) -> Double { Beat.at(n) }
let big = 1920.0 / 846

let free = Take("free-up")
/// It was filmed slower than the others, so its numbers turn smoothly. `f` is in seconds of a take four times slowed.
private func f(_ mark: String, _ n: Int, _ more: Double) -> Double { free.mark(mark, n) + more * free.slow / 4 }
private func f(_ mark: String, _ more: Double) -> Double { f(mark, 0, more) }
let clean = Panel(take: free, x: 0, y: 0, unit: big, map: [
    (0, f("full", -4.55)), (B(4), f("full", 0.05)), (B(4) + 0.35, f("up", 0.2)), (B(5.6), f("up", 0.5)), (B(7.5), f("there", 0)), (B(8) - 0.08, f("down", 1, -0.12)), (B(8), f("down", 1, 0.12)),
    // The question that comes here is cut.
    (B(8) + 0.08, f("up", 1, -0.05)), (B(9) - 0.05, f("gone", -0.03)), (B(9) + 0.4, f("gone", 1.3)), (B(10) - 0.08, f("freed", -0.04)), (B(10) - 0.06, f("freed", 0.06)), (B(10) + 0.9, f("freed", 3.1))], soft: [(B(10) - 0.07, 0.1)])

let slow = Take("slow")
let quit = Panel(take: slow, x: 3000, y: 380, unit: big, map: [
    (B(14) - 0.5, 0.6), (B(16.7), 1.3), (B(18.6), slow.mark("there")), (B(19) - 0.1, slow.mark("down") - 0.12), (B(19), slow.mark("down") + 0.14), (B(19) + 0.08, slow.mark("up") - 0.02), (B(19) + 0.25, slow.mark("up") + 0.5), (B(20) - 0.05, slow.mark("after") - 0.04), (B(20) + 0.8, slow.mark("after") + 2.8), (B(24), 9.8)])

let sharp = Take("upscale")
let photo = Panel(take: sharp, x: 3000, y: 2900, unit: 2.2, map: [
    (B(24) - 0.6, sharp.mark("right")), (B(26.7), sharp.mark("go")),
    // Only the middle of its way is in the close-up, and it crosses that at an even speed.
    (B(28), sharp.mark("go") + 2.8), (B(30.1), sharp.mark("go") + 6.3), (B(31.2), sharp.mark("left"))])

let say = Take("rules")
let rule = Panel(take: say, x: 0, y: 2900, unit: big, map: [
    (B(48) - 0.6, 0.55), (B(48.2), say.mark("type")), (B(50.9), say.mark("typed")), (B(51), 4.0), (B(51.7), say.mark("there")), (B(52) - 0.08, say.mark("down") - 0.1), (B(52), say.mark("down") + 0.12), (B(52) + 0.08, say.mark("up") - 0.02), (B(52) + 0.2, say.mark("up") + 0.02), (B(52) + 0.21, say.mark("card") + 0.35), (B(53.7) + 0.1, 8.2), (B(53.7) + 0.15, 9.9), (B(56.6), 10.8)], soft: [(B(52) + 0.21, 0.24)])
let told = Take("notice", clear: true)

let moved = Take("organize")
let sorted = Panel(take: moved, x: 0, y: 5400, unit: big, map: [
    (B(40) - 0.5, 0.6), (B(42.8), 0.9), (B(43.8), moved.mark("there")), (B(44) - 0.08, moved.mark("down") - 0.1), (B(44), moved.mark("down") + 0.14), (B(44) + 0.08, moved.mark("up") - 0.02), (B(44) + 0.13, moved.mark("go") - 0.03), (B(44) + 0.14, moved.mark("go") + 0.08), (B(45) - 0.07, moved.mark("done") - 0.02), (B(45) + 0.75, moved.mark("done") + 3.2), (B(48), 8.6)], soft: [(B(44) + 0.14, 0.12), (B(45) - 0.07, 0.1)])

// MARK: The wall of tools

let wall = Take("wall", clear: true)
/// The eight that flash by on the way to the drop, left to right, ending in the middle.
let quickly: [(Int, String, String)] = [(1, "trim-video", "Trim."), (19, "convert-images", "Convert."), (4, "video-to-gif", "Make GIFs."), (2, "compress-video", "Compress."), (45, "extract-text", "Extract text."), (18, "redact", "Redact."), (31, "blur-faces", "Blur faces."), (22, "remove-background", "Remove backgrounds.")]
let large = Take("tile-" + quickly[7].1)
struct Tile { let index: Int, x: Double, y: Double, wake: Double, quick: Int? }
let tileStep = (x: 212.0, y: 136.0), wallAt = short ? (x: 0.0, y: 800.0) : (x: 2300.0, y: 3750.0)
/// Each scene hangs close to the one before it, so a flight never crosses an empty stretch.
let toldAt = 4870.0, raceAt = 6500.0, wordsAt = (x: 2000.0, y: 7400.0)
let tiles: [Tile] = {
    var rest = (0..<105).filter { i in !quickly.contains { $0.0 == i } }.makeIterator()
    func tile(_ x: Double, _ y: Double, _ q: Int?, _ from: Double) -> Tile { Tile(index: q.map { quickly[$0].0 } ?? rest.next()!, x: wallAt.x + x * tileStep.x, y: wallAt.y + y * tileStep.y, wake: B(32) - 0.02 + hypot(x - from, y * 0.8) * 0.085, quick: q == 7 ? 7 : nil) }
    // Upright: seven across, and the eight come in from the left to the middle.
    if tall { var all: [Tile] = (0..<8).map { tile(Double($0) - 7, 0, $0, 0) } + (1...3).map { tile(Double($0), 0, nil, 0) }
        for r in 0..<13 { for c in 0..<7 { all.append(tile(Double(c) - 3, Double(r < 7 ? r - 7 : r - 6), nil, 0)) } }; return all + (-1...1).map { tile(Double($0), 7, nil, 0) } }
    // Twelve across. The last nine sit in the middle of their row.
    return (0..<105).map { slot in let r = slot / 12, c = slot % 12; return tile(Double(c) - 5.5 + (r == 8 ? 1.5 : 0), Double(r - 4), r == 4 && c < 8 ? c : nil, 1.5) }
}()
/// The last of the eight is the one the camera comes in on, before the drop.
let lone = tiles.first { $0.quick == 7 }!

func drawWall(_ m: inout Moment, _ t: Double) {
    guard t > B(short ? 13 : 30), t < B(40) + 0.1 else { return }
    let after = t > B(32) - 0.02, dim = part(t, B(33.6), B(34.1)) * 0.66
    for tile in tiles {
        if tile.quick != nil, t < B(34) { m.film(large, at: large.mark("wake") + max(-0.05, t - B(30.9)) * 4, x: tile.x, y: tile.y, width: 200, radius: 14) }
        else if tile.quick != nil { draw(&m, tile, t, tile.index, 1, 1, dim) }
        else if after { let since = t - tile.wake, k = spring(since, 0.46, 0.66); draw(&m, tile, t, tile.index, clamp(since / 0.1), 0.55 + 0.45 * k, dim) }
    }
}
private func draw(_ m: inout Moment, _ tile: Tile, _ t: Double, _ i: Int, _ opacity: Double, _ scale: Double, _ dim: Double) {
    guard opacity > 0 else { return }
    let at = wall.mark("wake") + max(0, t - tile.wake) * 4, crop = CGRect(x: Double(i % 12) * 212, y: Double(i / 12) * 136, width: 200, height: 124)
    m.film(wall, at: at, x: tile.x, y: tile.y, width: 200, crop: crop, radius: 14, opacity: opacity, shade: .init(0.035, 0.036, 0.042, Float(dim)), scale: scale, pic: wall.album[min(wall.index(at), wall.album.count - 1)])
}

// MARK: The race

/// Seconds for 12,006 files, 577 MB, from the benchmark in the README.
let ours = 0.445, theirs = 2.221
let go = B(64)
func race(_ m: inout Moment, _ t: Double) {
    guard t > B(61), t < B(71) + 0.1 else { return }
    let left = tall ? -470.0 : -800.0, top = raceAt, bar = tall ? 0.0 : 330.0, wide = tall ? 940.0 : 1000.0
    title(&m, "12,006 files.", t, at: B(62) - 0.4, until: tall ? B(69.7) : .infinity, x: left, y: top - 200, size: 230, left: true, high: -330, wrap: 172)
    lane(&m, t, "Pocketknife", ours, x: left, y: top + (tall ? 0 : 80), bar: bar, wide: wide, size: 52, seen: part(t, B(61.5), B(61.5) + 0.25), colour: Hue.files, wins: true)
    lane(&m, t, "fdupes", theirs, x: left, y: top + (tall ? 170 : 210), bar: bar, wide: wide, size: 52, seen: part(t, B(61.7), B(61.7) + 0.25), colour: .init(0.45, 0.46, 0.5))
    title(&m, "Finding every duplicate. Same files, same M3 Pro.", t, at: B(62.7), x: left, y: top + 330, size: tall ? 40 : 46, weight: .medium, colour: quiet, gap: 0.03, left: true, high: nil)
}
/// One runner: a name, a bar and a clock that both run at the real speed.
func lane(_ m: inout Moment, _ t: Double, _ name: String, _ takes: Double, x: Double, y: Double, bar: Double, wide: Double, size: Double, seen: Double, colour: SIMD3<Float>, wins: Bool = false, flat: Bool = false) {
    let since = t - go, k = clamp(since / takes), done = since - takes, pop = done > 0 ? 1 + (wins ? 0.3 : 0.14) * exp(-done * 8) * min(1, done / 0.03) : 1, high = size * 0.5
    m.type(name, x: x, y: y, size: size, weight: .semibold, colour: wins ? white : .init(0.75, 0.76, 0.8), opacity: seen, left: true, flat: flat)
    // Upright, the bar goes under the name.
    let line = y, y = bar == 0 ? y + size * 1.05 : y
    m.box(x: x + bar + wide / 2, y: y, width: wide, height: high, radius: high / 2, colour: .init(1, 1, 1, 0.1), opacity: seen, flat: flat)
    if k > 0 { let w = max(high, wide * k); if wins { m.shadow(x: x + bar + w / 2, y: y, width: w, height: high, radius: high / 2, soft: 26 + 40 * exp(-max(0, done) * 6) * (done > 0 ? 1 : 0), colour: .init(colour * 0.9, 0.6), opacity: seen, flat: flat) }; m.box(x: x + bar + w / 2, y: y, width: w, height: high, radius: high / 2, colour: .init(colour, 1), opacity: seen, flat: flat) }
    m.type(String(format: "%.2f s", min(max(0, (t * 60 + 1e-6).rounded(.down) / 60 - go), takes)), x: bar == 0 ? x + wide - Type.width("0.00 s", size * 1.1, .bold, true, digits: true) : x + bar + wide + size * 0.8, y: line, size: size * 1.1, round: true, digits: true, colour: done > 0 ? white : quiet, opacity: seen, scale: pop, left: true, flat: flat)
}

// MARK: The camera

/// Every flight takes at least half a second, and every line of words stays put for a second or more. Fewer beats get a cut, and none are missed.
let opening = [
    Hold(from: 0, to: B(5.5), a: clean.view(362, 88, across: 372, yaw: -0.11, pitch: 0.05, up: (352, 156, 330)), b: clean.view(372, 92, across: 340, yaw: -0.02, pitch: 0.02, up: (348, 153, 312))),
    Hold(from: B(7), to: B(8.6), a: clean.view(640, 140, across: 880, yaw: 0.03, pitch: 0.01, up: (890, 138, 300)), b: clean.view(640, 142, across: 855, yaw: 0.02, up: (896, 138, 290)), sharp: 2.2),
    Hold(from: B(10), to: short ? B(14) : B(12.6), a: clean.view(402, 92, across: 410, yaw: -0.05, pitch: 0.02, up: (350, 140, 330)), b: clean.view(398, 92, across: 380, yaw: -0.03, pitch: 0.015, up: (350, 138, 312)), sharp: 2.3)]
let ending = Hold(from: B(76) + 0.002, to: 60, a: View(x: 12000, y: 12540, near: tall ? 1.3 : 1.0), b: View(x: 12000, y: 12540, near: tall ? 1.44 : 1.13), sharp: 6)
let drop = [
    Hold(from: B(31.3), to: B(32) + 0.03, a: View(x: lone.x - 3, y: lone.y, near: tall ? 4.5 : 6.1), b: View(x: lone.x + 3, y: lone.y, near: tall ? 4.6 : 6.2), sharp: 2.2),
    Hold(from: B(35), to: B(38.7), a: View(x: wallAt.x, y: wallAt.y, near: tall ? 1.06 : 0.86, yaw: -0.10, pitch: 0.10, roll: -0.03), b: View(x: wallAt.x, y: wallAt.y, near: tall ? 0.98 : 0.80, yaw: 0.02, pitch: 0.0, roll: 0.0), sharp: 2.3, late: 0.34)]
let middle = [
    // Slow?
    Hold(from: B(14), to: B(16.7), a: quit.view(604, 122, across: 625, yaw: 0.06, pitch: 0.02, up: (556, 219, 530)), b: quit.view(604, 124, across: 598, yaw: 0.03, pitch: 0.015, up: (552, 217, 510)), sharp: 2.3),
    Hold(from: B(18), to: B(22.7), a: quit.view(637, 350, across: 935, yaw: -0.02, pitch: 0.01, up: (637, 330, 700)), b: quit.view(637, 318, across: 835, yaw: 0.01, up: (637, 320, 665)), sharp: 2.2),
    // 4K
    Hold(from: B(24), to: B(26.7), a: photo.view(708, 345, across: 1070, yaw: -0.05, pitch: 0.03, up: (850, 352, 640)), b: photo.view(714, 348, across: 1030, yaw: -0.03, pitch: 0.02, up: (856, 350, 620)), sharp: 2.3),
    Hold(from: B(28), to: B(30.1), a: photo.view(690, 440, across: 345, yaw: 0.02, up: (690, 432, 260)), b: photo.view(676, 436, across: 320, yaw: -0.02, up: (680, 432, 244)), sharp: 2.2)]
let later = [
    // Organize
    Hold(from: B(40), to: B(42.7), a: sorted.view(637, 196, across: 880, yaw: 0.05, pitch: 0.025, up: (478, 210, 530)), b: sorted.view(637, 198, across: 855, yaw: 0.02, pitch: 0.015, up: (482, 210, 516)), sharp: 2.3),
    Hold(from: B(43.9), to: B(tall ? 44.3 : 47), a: sorted.view(637, 478, across: 880, yaw: -0.02, up: (760, 470, 560)), b: sorted.view(637, 396, across: 780, yaw: 0.0, up: (756, 468, 556)), sharp: 2.2)]
    + (tall ? [Hold(from: B(45.5), to: B(47), a: sorted.view(637, 0, across: 1, up: (637, 372, 760)), b: sorted.view(637, 0, across: 1, up: (637, 370, 730)), sharp: 2.2)] : []) + [
    // Say it once.
    Hold(from: B(48), to: B(52.4), a: rule.view(637, 316, across: 675, yaw: 0.05, pitch: 0.025, up: (637, 292, 590)), b: rule.view(637, 319, across: 640, yaw: 0.0, pitch: 0.01, up: (637, 297, 560)), sharp: 2.3),
    Hold(from: B(53.8), to: B(56.5), a: rule.view(790, 190, across: 540, yaw: -0.03, pitch: 0.02, up: (806, 190, 465)), b: rule.view(794, 194, across: 508, yaw: -0.02, pitch: 0.015, up: (810, 192, 448)), sharp: 2.2),
    Hold(from: B(57.9), to: B(60.7), a: View(x: 500, y: toldAt + (tall ? 30 : 0), near: tall ? 0.92 : 1.42, yaw: 0.06, pitch: 0.02), b: View(x: 500, y: toldAt + (tall ? 30 : 0), near: tall ? 1.0 : 1.54, yaw: 0.0), sharp: 2.3),
    // The race
    Hold(from: B(62), to: B(69.6), a: View(x: tall ? 0 : -40, y: raceAt - 20, near: tall ? 0.97 : 1.04, yaw: 0.05, pitch: 0.02), b: View(x: tall ? 0 : -40, y: raceAt - 20, near: tall ? 1.05 : 1.11, yaw: -0.01), sharp: 2.3),
    // The words
    Hold(from: B(71), to: B(76) - 0.002, a: View(x: wordsAt.x, y: wordsAt.y, near: 0.98, yaw: 0.07), b: View(x: wordsAt.x, y: wordsAt.y, near: 1.07, yaw: 0.0), sharp: 2.3)]
/// The same stretch, this many seconds sooner.
func sooner(_ h: Hold, _ by: Double) -> Hold { Hold(from: h.from - by, to: h.to - by, a: h.a, b: h.b, sharp: h.sharp, late: h.late) }
let camera = short ? Camera(holds: opening + drop.enumerated().map { let h = sooner($1, joins[0].1); return $0 == 0 ? h : Hold(from: h.from, to: B(24) - 0.002, a: h.a, b: h.b, sharp: h.sharp, late: h.late) } + [sooner(ending, joins[1].1)], hits: [(B(0), 0.03), (B(4), 0.022), (B(8), 0.02), (B(10), 0.03), (B(18), 0.02), (B(20), 0.02)])
    : Camera(holds: opening + middle + drop + later + [ending], hits: [(B(0), 0.03), (B(4), 0.022), (B(8), 0.02), (B(10), 0.03), (B(14), 0.015), (B(19), 0.022), (B(20), 0.03), (B(24), 0.015), (B(34), 0.02), (B(36), 0.02), (B(44), 0.022), (B(45), 0.03), (B(52), 0.022), (B(58), 0.03), (B(64), 0.015), (B(65), 0.03), (B(69), 0.015), (B(71), 0.02), (B(72), 0.02), (B(73), 0.025)])

let iconParts: [String: MTLTexture] = Dictionary(uniqueKeysWithValues: ["tile", "orange", "teal", "purple", "handle"].map { n in
    var r = CGRect.zero; return (n, picture(NSImage(contentsOf: place.appendingPathComponent("takes/icon-\(n).png"))!.cgImage(forProposedRect: &r, context: nil, hints: nil)!)) })
/// The app's icon, whose blades swing out of the handle. `width` is the whole 1024 of it.
func icon(_ m: inout Moment, x: Double, y: Double, width: Double, opacity: Double, scale: Double, open: (Int) -> Double) {
    let u = width / 1024 * scale, k = u * 1.12, cx = x - 40 * u, cy = y + 4 * u
    m.image(iconParts["tile"]!, x: x, y: y, width: 1024 * u, opacity: opacity)
    for (i, one) in [("orange", 70.0), ("teal", 22.0), ("purple", -26.0)].enumerated() {
        // Folded, a blade lies along the handle. It turns on the pin at 400, 380 of the 640 square.
        let turn = mix(-118, one.1, open(i)) * .pi / 180, dx = -80.0, dy = -60.0, px = cx + 80 * k, py = cy + 60 * k
        m.image(iconParts[one.0]!, x: px + (dx * cos(turn) - dy * sin(turn)) * k, y: py + (dx * sin(turn) + dy * cos(turn)) * k, width: 640 * k, opacity: opacity * (open(i) > 0.001 ? 1 : 0), turn: turn)
    }
    m.image(iconParts["handle"]!, x: cx, y: cy, width: 640 * k, opacity: opacity)
}

func glow(_ m: inout Moment, _ t: Double, _ a: Double, _ b: Double, _ colour: SIMD3<Float>) { let k = part(t, a - 0.3, a) * (1 - part(t, b - 0.3, b)); if tall { m.light(x: -80, y: -420, width: 1700, height: 2100, colour: colour * 0.18, strength: k) } else { m.light(x: -260, y: -240, width: 2300, height: 1500, colour: colour * 0.18, strength: k) } }

func moment(_ now: Double, _ frame: CGSize) -> Moment {
    let t = film(now); var m = Moment(frame); m.camera = camera.view(now); let shut = B(76)
    glow(&m, t, -1, short ? B(32) : B(14), Hue.files); if !short { glow(&m, t, B(14), B(24), Hue.mac); glow(&m, t, B(24), B(31), Hue.warm) }; if !short { glow(&m, t, B(40), B(48), Hue.warm); glow(&m, t, B(48), B(71), Hue.files); glow(&m, t, B(71), shut, Hue.lilac) }

    // It noticed.
    let up = clean.spot(238, 52)
    clean.draw(&m, t, on: 0...(short ? B(32) - 0.02 : B(14)), pointer: part(t, B(5.4), B(5.8)) * (1 - part(t, B(8.4), B(8.8))), press: [B(8)])
    title(&m, tall ? "Your Mac| is a mess." : "Your Mac is a mess.", t, at: -0.7, until: B(4) - 0.24, x: up.x, y: up.y - 62, size: 78, left: true)
    title(&m, "It noticed.", t, at: B(4) - 0.15, until: B(7.6), x: up.x, y: up.y - 62, size: 78, left: true)

    if !short {
        // Slow?
        let slowUp = quit.spot(327, 56); quit.draw(&m, t, on: B(12.6)...(B(24) + 0.1), pointer: part(t, B(16.8), B(17.2)) * (1 - part(t, B(19.4), B(19.8))), press: [B(19)])
        title(&m, "Slow?", t, at: B(14) - 0.2, until: B(16.7), x: slowUp.x, y: slowUp.y - 52, size: 96, left: true)
        if tall { title(&m, "Not anymore.", t, at: B(20) - 0.05, until: B(22.7), x: 0, y: 0, size: 0, wrap: 140) }

        // 4K
        let photoUp = photo.spot(240, 155); photo.draw(&m, t, on: B(22.6)...(B(31.3) + 0.1), opacity: 1 - part(t, B(30.5), B(31.2)))
        title(&m, "4K upscaling. On your Mac.", t, at: B(24) - 0.25, until: tall ? B(26.7) : .infinity, x: photoUp.x, y: photoUp.y - 78, size: 118, gap: 0.06, left: true)
    }

    // The drop
    drawWall(&m, t)
    title(&m, "100+ tools.", t, at: B(34) - 0.12, until: B(short ? 40 : 38.4), x: 0, y: -84, size: 190, flat: true, high: -100, wrap: 176); title(&m, "One app.", t, at: B(36) - 0.12, until: B(short ? 40 : 38.4), x: 0, y: 110, size: 190, flat: true, high: 90, wrap: 176)

    // Organize
    if !short {
        let sortUp = sorted.spot(236, 52); sorted.draw(&m, t, on: B(38.7)...(B(48) + 0.1), pointer: part(t, B(42.7), B(43.1)) * (1 - part(t, B(44.4), B(44.8))), press: [B(44)])
        title(&m, "Claude suggests. You decide.", t, at: B(40) - 0.2, until: B(tall ? 42.7 : 45), x: sortUp.x, y: sortUp.y - 66, size: 118, gap: 0.09, left: true, wrap: 122)
    }

    // Upright, the app's own words are small, so a few more go above them.
    if tall, !short { title(&m, "Undo anytime.", t, at: B(45) - 0.02, until: B(47), x: 0, y: 0, size: 0, wrap: 140); title(&m, "Check the plan.", t, at: B(53.8) - 0.15, until: B(56.5), x: 0, y: 0, size: 0, wrap: 134) }

    // Say it once.
    rule.draw(&m, t, on: B(46)...B(58.6), pointer: part(t, B(50.9), B(51.3)) * (1 - part(t, B(52.4), B(52.8))), press: [B(52)])
    if tall { title(&m, "Just say it.", t, at: B(48) - 0.15, until: B(52.3), x: 0, y: 0, size: 0) }
    if t > B(56.5), t < B(62) + 0.1 {
        title(&m, "It does the rest.", t, at: B(57.9) - 0.2, until: tall ? B(60.7) : .infinity, x: 500, y: toldAt - 160, size: 116, high: -230, wrap: 128)
        let since = t - B(58) + 0.03, k = spring(since, 0.46, 0.72), w = 1000.0, h = 1000.0 * 72 / 340, seen = clamp(since / 0.1), x = 500 + (1 - k) * 420, y = toldAt + 65
        m.shadow(x: x, y: y + 26, width: w * 0.96, height: h, radius: 46, soft: 44, opacity: seen); m.film(told, at: told.times[0] + 0.3, x: x, y: y, width: w, opacity: seen)
    }

    race(&m, t)

    // The words stay once they've come, so there's time for all three.
    for (i, one) in [("No subscription.", 71.0), ("Open source.", 72.0), ("Runs on your Mac.", 73.0)].enumerated() { title(&m, one.0, t, at: B(one.1) - (tall && i == 0 ? 0.3 : 0.15), x: wordsAt.x, y: wordsAt.y + Double(i - 1) * (tall ? 170 : 240), size: 200, gap: 0.06, wrap: 116, here: true) }

    // The end
    if t > shut {
        let s = t - shut, k = spring(s - 0.05, 0.6, 0.72); m.light(x: 0, y: -120, width: 1700, height: 1200, colour: Hue.files * 0.2, strength: part(s, 0, 1.2))
        icon(&m, x: 12000, y: 12340, width: 330, opacity: clamp((s - 0.05) / 0.2), scale: 0.8 + 0.2 * k) { i in spring(s - 0.42 - Double(2 - i) * 0.11, 0.5, 0.62) }
        title(&m, "Pocketknife", t, at: shut + 0.75, x: 12000, y: 12590, size: 130, high: nil); title(&m, "Free and open source.", t, at: shut + 1.5, x: 12000, y: 12714, size: 64, weight: .semibold, colour: quiet, high: nil)
        title(&m, "github.com/emnetu/pocketknife", t, at: shut + 2.2, x: 12000, y: 12826, size: 52, weight: .medium, colour: .init(0.45, 0.68, 1), high: nil)
    }
    return m
}
