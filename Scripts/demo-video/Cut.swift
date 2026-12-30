import AppKit
import Metal
import simd

// The film itself: what is where, what moves when, and where the camera looks. Everything lands on the song's beats.

/// `demo … tall` makes the upright version, and CUT=short the 15-second one.
let tall = CommandLine.arguments.contains("tall"), short = ProcessInfo.processInfo.environment["CUT"] == "short"
/// The short cut plays parts of the long one. Each starts at a beat of its own and shows the film from another. Both sides of a join are mid-flight.
let joins: [(Double, Double)] = [(0, 0), (B(7.62), B(27.62)), (B(15.62), B(11.62)), (B(19.62), B(47.62))]
func film(_ t: Double) -> Double { guard short, let j = joins.last(where: { $0.0 <= t }) else { return t }; return t - j.0 + j.1 }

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
        m.film(take, at: at((t * 60 + 1e-6).rounded(.down) / 60), x: x, y: y, width: w, radius: r, opacity: opacity)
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
    // Upright, there's room above the app for the words, so they stay there on a few lines.
    if tall, let high { stack(&m, s, t, at: at, until: until, x: here ? x : 0, y: here ? y : high, flat: !here, size: wrap, weight: weight, colour: colour, gap: gap); return }
    let parts = s.split(separator: " ").map(String.init), space = Type.width("a b", 100, weight) - Type.width("ab", 100, weight), sizes = parts.map { Type.width($0, 100, weight) }, all = (sizes.reduce(0, +) + space * Double(parts.count - 1)) * size / 100
    var at_ = left ? x : x - all / 2; let gone = inCubic(part(t, until, until + 0.2))
    for (i, w) in parts.enumerated() { let since = t - at - Double(i) * gap, k = spring(since, 0.42, 0.82), seen = clamp(since / 0.16), wide = sizes[i] * size / 100
        m.type(w, x: at_ + wide / 2, y: y + (1 - k) * size * 0.42 + gone * size * away, size: 100, weight: weight, colour: colour, opacity: seen * (1 - gone), blur: max(clamp(1 - since / 0.24) * 0.9, gone * 0.9), scale: size / 100 * (1 + (1 - k) * 0.05), flat: flat); at_ += wide + space * size / 100 }
}

private func stack(_ m: inout Moment, _ s: String, _ t: Double, at: Double, until: Double, x: Double, y: Double, flat: Bool, size: Double, weight: NSFont.Weight, colour: SIMD3<Float>, gap: Double) {
    var lines: [[String]] = [[]]
    for w in s.split(separator: " ").map(String.init) { if let l = lines.last, !l.isEmpty, Type.width((l + [w]).joined(separator: " "), 100, weight) * size / 100 > 960 || l.last!.hasSuffix(".") { lines.append([w]) } else { lines[lines.count - 1].append(w) } }
    var n = 0; for (i, l) in lines.enumerated() { title(&m, l.joined(separator: " "), t, at: at + Double(n) * gap, until: until, x: x, y: y + (Double(i) - Double(lines.count - 1) / 2) * size * 1.06, size: size, weight: weight, colour: colour, gap: gap, flat: flat, high: nil); n += l.count }
}

// MARK: Takes and places

func B(_ n: Double) -> Double { Beat.at(n) }
let big = 1920.0 / 846

let free = Take("free-up")
let clean = Panel(take: free, x: 0, y: 0, unit: big, map: [
    (0, 2.6), (B(2), free.mark("full") + 0.05), (B(2) + 0.35, free.mark("up") + 0.2), (1.4, free.mark("up") + 0.5), (B(4) - 0.13, free.mark("there")), (B(4) - 0.08, free.mark("down", 1) - 0.12), (B(4), free.mark("down", 1) + 0.12),
    // The question that comes here is cut, and the camera uses the time to get back to the number.
    (B(4) + 0.08, free.mark("up", 1) - 0.05), (B(5) - 0.05, free.mark("gone") - 0.03), (B(5) + 0.5, free.mark("gone") + 1.3), (B(6) - 0.08, free.mark("freed") - 0.04), (B(6) - 0.06, free.mark("freed") + 0.06), (B(6) + 0.9, free.mark("freed") + 3.1)])

let slow = Take("slow")
let quit = Panel(take: slow, x: 3000, y: 380, unit: big, map: [
    (B(8) - 0.4, 0.6), (B(9), 1.3), (B(10) - 0.1, slow.mark("down") - 0.12), (B(10), slow.mark("down") + 0.14), (B(10) + 0.08, slow.mark("up") - 0.02), (B(10) + 0.2, slow.mark("up") + 0.4), (B(11) - 0.03, slow.mark("after") - 0.04), (B(11) + 0.7, slow.mark("after") + 2.8), (B(12) + 0.6, 9.8)])

let sharp = Take("upscale")
let sweepFrom = B(12.8), sweepTo = B(15) - 0.1
let photo = Panel(take: sharp, x: 3000, y: 2900, unit: 2.2, map: [
    (B(12) - 0.6, sharp.mark("right")), (sweepFrom, sharp.mark("go")), (sweepTo, sharp.mark("left")), (B(16) + 0.5, sharp.mark("up") - 0.1)])

let say = Take("rules")
let rule = Panel(take: say, x: 0, y: 2900, unit: big, map: [
    (B(16) - 0.4, 0.55), (B(16) + 0.1, say.mark("type")), (B(18.4), say.mark("typed")), (B(18.45), 4.0), (B(19) - 0.08, say.mark("down") - 0.1), (B(19), say.mark("down") + 0.12), (B(19) + 0.08, say.mark("up") - 0.02), (B(19) + 0.16, say.mark("card") - 0.02), (B(20) + 0.1, 8.2), (B(20) + 0.15, 9.9), (B(21) - 0.08, say.mark("down", 1) - 0.1), (B(21), say.mark("down", 1) + 0.12), (B(21) + 0.08, say.mark("up", 1) - 0.02), (B(21) + 0.7, 14.7)])
let told = Take("notice", clear: true)

let picks = Take("sweep")
let shots = Panel(take: picks, x: 700, y: 5700, unit: big, map: [(B(24) - 0.3, picks.mark("down") + 0.1), (B(25.5) - 0.1, picks.mark("full")), (B(26) + 0.4, picks.mark("up"))])
let rooms = Take("map")
let space = Panel(take: rooms, x: -1484, y: 6500, unit: big, map: [(B(25.5) - 0.35, 1.0), (B(26.5) - 0.08, rooms.mark("down") - 0.1), (B(26.5), rooms.mark("down") + 0.12), (B(26.5) + 0.08, rooms.mark("up") - 0.02), (B(28) + 0.1, 5.8)])

let copied = Take("copies-list")
/// A slower scroll than the one filmed: where it should be by now, turned back into when it was there.
let twins = Panel(take: copied, x: 0, y: 11900, unit: big, map: [(B(39), copied.mark("roll") - 0.05)] + (0...60).map { i in
    let u = Double(i) / 60, k = 0.34 * inOut(u); return (mix(B(39) + 0.15, B(43.4), u), copied.mark("roll") + (copied.mark("end") - copied.mark("roll")) * cbrt(k / 4)) })

let moved = Take("organize")
let sorted = Panel(take: moved, x: 3000, y: 10500, unit: big, map: [
    (B(44) - 0.4, 0.6), (B(45), 1.0), (B(46) - 0.08, moved.mark("down") - 0.1), (B(46), moved.mark("down") + 0.14), (B(46) + 0.08, moved.mark("up") - 0.02), (B(47) - 0.03, moved.mark("done") - 0.02), (B(47) + 0.8, moved.mark("done") + 3.2), (B(48) + 0.5, 8.6)])

// MARK: The wall of tools

let wall = Take("wall", clear: true)
/// The eight that flash by on the way to the drop, left to right, ending in the middle.
let quickly: [(Int, String, String)] = [(1, "trim-video", "Trim."), (19, "convert-images", "Convert."), (4, "video-to-gif", "Make GIFs."), (2, "compress-video", "Compress."), (45, "extract-text", "Extract text."), (18, "redact", "Redact."), (31, "blur-faces", "Blur faces."), (22, "remove-background", "Remove backgrounds.")]
let large = quickly.map { Take("tile-" + $0.1) }
struct Tile { let index: Int, x: Double, y: Double, wake: Double, quick: Int? }
let tileStep = (x: 212.0, y: 136.0), wallAt = (x: 0.0, y: 8000.0)
let tiles: [Tile] = {
    var rest = (0..<105).filter { i in !quickly.contains { $0.0 == i } }.makeIterator()
    func tile(_ x: Double, _ y: Double, _ q: Int?, _ from: Double) -> Tile { Tile(index: q.map { quickly[$0].0 } ?? rest.next()!, x: wallAt.x + x * tileStep.x, y: wallAt.y + y * tileStep.y, wake: B(32) - 0.02 + hypot(x - from, y * 0.8) * 0.062, quick: q) }
    // Upright: seven across, and the eight come in from the left to the middle.
    if tall { var all: [Tile] = (0..<8).map { tile(Double($0) - 7, 0, $0, 0) } + (1...3).map { tile(Double($0), 0, nil, 0) }
        for r in 0..<13 { for c in 0..<7 { all.append(tile(Double(c) - 3, Double(r < 7 ? r - 7 : r - 6), nil, 0)) } }; return all + (-1...1).map { tile(Double($0), 7, nil, 0) } }
    // Twelve across. The last nine sit in the middle of their row.
    return (0..<105).map { slot in let r = slot / 12, c = slot % 12; return tile(Double(c) - 5.5 + (r == 8 ? 1.5 : 0), Double(r - 4), r == 4 && c < 8 ? c : nil, 1.5) }
}()
func quickAt(_ k: Int) -> Double { B(28 + Double(k) / 2) }

func drawWall(_ m: inout Moment, _ t: Double) {
    guard t > B(27), t < B(36) + 0.6 else { return }
    let after = t > B(32) - 0.02, dim = part(t, B(33.5), B(33.9)) * 0.66
    for tile in tiles {
        if let k = tile.quick {
            let on = quickAt(k); guard after || abs(t - on) < 0.6 else { continue }
            let at = large[k].mark("wake") + max(-0.05, t - on + 0.04) * 4
            let lit = after ? 1.0 : 1 - 0.75 * part(t, on + 0.24, on + 0.5)
            if after, t > B(32) + 0.9 { draw(&m, tile, t, tile.index, 1, 1, dim) }
            else { m.film(large[k], at: at, x: tile.x, y: tile.y, width: 200, radius: 14, opacity: lit) }
        } else if after { let since = t - tile.wake, k = spring(since, 0.42, 0.62); draw(&m, tile, t, tile.index, clamp(since / 0.09), 0.55 + 0.45 * k, dim) }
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
func race(_ m: inout Moment, _ t: Double) {
    guard t > B(35.5), t < B(44) + 0.4 else { return }
    let go = B(37), left = tall ? -470.0 : -800.0, top = 10500.0, bar = tall ? 0.0 : 330.0, wide = tall ? 940.0 : 1000.0
    title(&m, "12,006 files.", t, at: B(36) - 0.14, until: tall ? B(38) + 0.12 : .infinity, x: left, y: top - 200, size: 230, left: true, high: -330, wrap: 172)
    if t < B(39) {
        lane(&m, t, "Pocketknife", ours, x: left, y: top + (tall ? 0 : 80), bar: bar, wide: wide, size: 52, seen: part(t, B(36.4), B(36.4) + 0.2), colour: Hue.files, wins: true)
        lane(&m, t, "fdupes", theirs, x: left, y: top + (tall ? 170 : 210), bar: bar, wide: wide, size: 52, seen: part(t, B(36.55), B(36.55) + 0.2), colour: .init(0.45, 0.46, 0.5))
    }
    title(&m, "Finding every duplicate. Same files, same M3 Pro.", t, at: B(36.7), until: B(38) + 0.12, x: left, y: top + 330, size: tall ? 38 : 40, weight: .medium, colour: quiet, gap: 0.03, left: true, high: nil)
    twins.draw(&m, t, on: (tall ? B(38) + 0.14 : B(38))...(B(44) + 0.1))
    // It's still going, so it stays in the picture.
    let k = spring(t - B(39) + 0.05, 0.45, 0.8) * (1 - inCubic(part(t, B(43.3), B(43.6)))), w = tall ? 980.0 : 1240.0, y = m.frame.height / 2 - (tall ? 330 : 90) + (1 - k) * 260
    if t > B(39) - 0.05, t < B(43.7) {
        m.shadow(x: 0, y: y + 18, width: w, height: 100, radius: 50, soft: 40, colour: .init(0, 0, 0, 0.7), flat: true); m.box(x: 0, y: y, width: w, height: 100, radius: 50, colour: .init(0.13, 0.135, 0.15, 0.97), flat: true); m.box(x: 0, y: y, width: w, height: 100, radius: 50, colour: .init(1, 1, 1, 0.16), line: 1.5, flat: true)
        lane(&m, t, "fdupes", theirs, x: -w / 2 + 50, y: y, bar: 180, wide: w - 430, size: 42, seen: 1, colour: .init(0.62, 0.63, 0.68), flat: true)
    }
}
/// One runner: a name, a bar and a clock that both run at the real speed.
func lane(_ m: inout Moment, _ t: Double, _ name: String, _ takes: Double, x: Double, y: Double, bar: Double, wide: Double, size: Double, seen: Double, colour: SIMD3<Float>, wins: Bool = false, flat: Bool = false) {
    let since = t - B(37), k = clamp(since / takes), done = since - takes, pop = done > 0 ? 1 + (wins ? 0.3 : 0.14) * exp(-done * 8) * min(1, done / 0.03) : 1, high = size * 0.5
    m.type(name, x: x, y: y, size: size, weight: .semibold, colour: wins ? white : .init(0.75, 0.76, 0.8), opacity: seen, left: true, flat: flat)
    // Upright, the bar goes under the name.
    let line = y, y = bar == 0 ? y + size * 1.05 : y
    m.box(x: x + bar + wide / 2, y: y, width: wide, height: high, radius: high / 2, colour: .init(1, 1, 1, 0.1), opacity: seen, flat: flat)
    if k > 0 { let w = max(high, wide * k); if wins { m.shadow(x: x + bar + w / 2, y: y, width: w, height: high, radius: high / 2, soft: 26 + 40 * exp(-max(0, done) * 6) * (done > 0 ? 1 : 0), colour: .init(colour * 0.9, 0.6), opacity: seen, flat: flat) }; m.box(x: x + bar + w / 2, y: y, width: w, height: high, radius: high / 2, colour: .init(colour, 1), opacity: seen, flat: flat) }
    m.type(String(format: "%.2f s", min(max(0, (t * 60 + 1e-6).rounded(.down) / 60 - B(37)), takes)), x: bar == 0 ? x + wide - Type.width("0.00 s", size * 1.1, .bold, true, digits: true) : x + bar + wide + size * 0.8, y: line, size: size * 1.1, round: true, digits: true, colour: done > 0 ? white : quiet, opacity: seen, scale: pop, left: true, flat: flat)
}

// MARK: The camera

func quickHold(_ k: Int) -> Hold { let t = tiles.first { $0.quick == k }!, at = quickAt(k); return Hold(from: at - 0.01, to: at + (k == 7 ? 0.19 : 0.1), a: View(x: t.x - 4, y: t.y + 9, near: tall ? 4.5 : 6.1), b: View(x: t.x + 4, y: t.y + 9, near: tall ? 4.62 : 6.25), sharp: 2.2) }
let camera = Camera(holds: [
    Hold(from: 0, to: B(3) - 0.02, a: clean.view(362, 88, across: 366, yaw: -0.11, pitch: 0.05, up: (352, 156, 330)), b: clean.view(372, 92, across: 340, yaw: -0.02, pitch: 0.02, up: (348, 153, 312))),
    Hold(from: B(4) - 0.13, to: B(4) + 0.05, a: clean.view(926, 116, across: 300, yaw: 0.06, up: (915, 128, 235)), b: clean.view(934, 116, across: 284, yaw: 0.075, up: (921, 128, 225)), sharp: 2.6),
    Hold(from: B(5) - 0.05, to: B(6) - 0.2, a: clean.view(392, 130, across: 380, yaw: -0.07, pitch: 0.03, up: (350, 152, 330)), b: clean.view(392, 128, across: 370, yaw: -0.055, pitch: 0.025, up: (350, 150, 320)), sharp: 2.6),
    Hold(from: B(6) + 0.1, to: B(7) + 0.12, a: clean.view(362, 74, across: 288, yaw: -0.045, pitch: 0.02, up: (348, 120, 310)), b: clean.view(364, 76, across: 276, yaw: -0.03, pitch: 0.015, up: (348, 120, 298)), sharp: 2.0),
    // Slow?
    Hold(from: B(8), to: B(9) + 0.12, a: quit.view(596, 122, across: 590, yaw: 0.07, pitch: 0.02, up: (556, 219, 530)), b: quit.view(592, 124, across: 566, yaw: 0.04, pitch: 0.015, up: (552, 217, 515)), sharp: 3.0),
    Hold(from: B(10) - 0.12, to: B(10) + 0.05, a: quit.view(806, 520, across: 350, yaw: -0.05, up: (800, 512, 290)), b: quit.view(810, 522, across: 342, yaw: -0.055, up: (803, 514, 282)), sharp: 2.4),
    Hold(from: B(11) - 0.08, to: B(12) - 0.2, a: quit.view(637, 330, across: 800, yaw: 0.02, pitch: 0.02, up: (620, 318, 600)), b: quit.view(637, 332, across: 768, yaw: 0.005, pitch: 0.01, up: (618, 318, 585)), sharp: 2.6),
    // 4K
    Hold(from: B(12) + 0.02, to: B(12.8), a: photo.view(708, 345, across: 1070, yaw: -0.05, pitch: 0.03, up: (850, 352, 640)), b: photo.view(716, 348, across: 1035, yaw: -0.03, pitch: 0.02, up: (856, 350, 625)), sharp: 3.0),
    Hold(from: sweepFrom + 0.27, to: B(14.6), a: photo.view(690, 440, across: 345, yaw: 0.02, up: (690, 432, 260)), b: photo.view(676, 436, across: 320, yaw: -0.02, up: (680, 432, 244)), sharp: 2.2),
    Hold(from: B(15), to: B(16) - 0.22, a: photo.view(701, 372, across: 1100, up: (540, 352, 640)), b: photo.view(701, 368, across: 1140, up: (544, 354, 655)), sharp: 2.4),
    // Say it once.
    Hold(from: B(16) - 0.0, to: B(18) + 0.05, a: rule.view(637, 302, across: 655, yaw: 0.06, pitch: 0.03, up: (637, 292, 580)), b: rule.view(637, 305, across: 625, yaw: 0.0, pitch: 0.015, up: (637, 297, 556)), sharp: 3.0),
    Hold(from: B(19) - 0.1, to: B(19) + 0.06, a: rule.view(790, 440, across: 330, yaw: -0.03, up: (765, 440, 290)), b: rule.view(796, 440, across: 322, yaw: -0.035, up: (770, 440, 282)), sharp: 2.4),
    Hold(from: B(20) - 0.1, to: B(20) + 0.22, a: rule.view(790, 190, across: 520, yaw: -0.03, pitch: 0.02, up: (806, 190, 465)), b: rule.view(796, 196, across: 500, yaw: -0.035, pitch: 0.015, up: (810, 192, 452)), sharp: 2.4),
    Hold(from: B(21) - 0.1, to: B(21) + 0.08, a: rule.view(950, 672, across: 330, yaw: -0.05, up: (930, 660, 270)), b: rule.view(956, 674, across: 322, yaw: -0.055, up: (936, 662, 262)), sharp: 2.4),
    Hold(from: B(22) - 0.06, to: B(24) - 0.3, a: View(x: 500, y: tall ? 4300 : 4270, near: tall ? 0.92 : 1.42, yaw: 0.06, pitch: 0.02), b: View(x: 500, y: tall ? 4300 : 4270, near: tall ? 1.0 : 1.56, yaw: 0.0), sharp: 3.0),
    // The burst
    Hold(from: B(24) - 0.02, to: B(25.5) - 0.24, a: shots.view(532, 165, across: 690, yaw: 0.05, pitch: 0.03, up: (468, 210, 500)), b: shots.view(536, 168, across: 668, yaw: 0.01, pitch: 0.02, up: (470, 208, 486)), sharp: 3.0),
    Hold(from: B(25.5), to: B(26.5) + 0.03, a: space.view(622, 212, across: 850, yaw: -0.04, pitch: 0.02, up: (480, 218, 530)), b: space.view(620, 210, across: 830, yaw: -0.02, pitch: 0.01, up: (476, 214, 512)), sharp: 3.0),
    Hold(from: B(26.5) + 0.25, to: B(28) - 0.26, a: space.view(637, 262, across: 875, up: (490, 252, 560)), b: space.view(637, 264, across: 895, up: (492, 254, 572)), sharp: 1.8),
] + (0..<8).map(quickHold) + [
    // The drop
    Hold(from: B(32) + 0.75, to: B(36) - 0.24, a: View(x: 0, y: 8000, near: tall ? 1.06 : 0.86, yaw: -0.10, pitch: 0.10, roll: -0.03), b: View(x: 0, y: 8000, near: tall ? 0.98 : 0.80, yaw: 0.02, pitch: 0.0, roll: 0.0), sharp: 2.6, late: 0.32),
    // The race
    Hold(from: B(36), to: B(38) + 0.12, a: View(x: tall ? 0 : -40, y: 10480, near: tall ? 0.98 : 1.0, yaw: 0.05, pitch: 0.02), b: View(x: tall ? 0 : -40, y: 10480, near: tall ? 1.05 : 1.07, yaw: 0.0), sharp: 3.0),
    Hold(from: B(39), to: B(43.5), a: twins.view(560, 205, across: 710, yaw: -0.05, pitch: 0.03, up: (470, 345, 510)), b: twins.view(606, 232, across: 800, yaw: 0.02, pitch: 0.01, up: (486, 340, 545)), sharp: 2.8),
    // Organize
    Hold(from: B(44), to: B(45) + 0.08, a: sorted.view(588, 180, across: 770, yaw: 0.06, pitch: 0.03, up: (478, 210, 530)), b: sorted.view(596, 186, across: 750, yaw: 0.02, pitch: 0.02, up: (486, 208, 518)), sharp: 3.0),
    Hold(from: B(46) - 0.12, to: B(46) + 0.05, a: sorted.view(915, 650, across: 360, yaw: -0.05, up: (890, 632, 290)), b: sorted.view(921, 652, across: 350, yaw: -0.055, up: (896, 634, 282)), sharp: 2.4),
    Hold(from: B(47) - 0.08, to: B(48) - 0.2, a: sorted.view(637, 372, across: 690, yaw: 0.02, up: (637, 330, 690)), b: sorted.view(637, 372, across: 650, yaw: 0.0, up: (637, 330, 672)), sharp: 2.4),
    // The words
    Hold(from: B(48), to: B(49) + 0.1, a: View(x: 3000, y: 12500, near: 1.0, yaw: 0.1), b: View(x: 3000, y: 12500, near: 1.08, yaw: 0.05), sharp: 3.0),
    Hold(from: B(49.5), to: B(50.5) + 0.1, a: View(x: 5000, y: 12500, near: 1.0, yaw: 0.08), b: View(x: 5000, y: 12500, near: 1.08, yaw: 0.03), sharp: 2.6),
    Hold(from: B(51), to: B(52) - 0.02, a: View(x: 7000, y: 12500, near: 1.0, yaw: 0.06), b: View(x: 7000, y: 12500, near: 1.06, yaw: 0.02), sharp: 2.6),
    Hold(from: B(52) + 0.02, to: 40, a: View(x: 12000, y: 12540, near: tall ? 1.3 : 1.0), b: View(x: 12000, y: 12540, near: tall ? 1.4 : 1.1), sharp: 8),
], hits: [(B(0), 0.03), (B(2), 0.022), (B(4), 0.02), (B(5), 0.022), (B(6), 0.03), (B(10), 0.022), (B(11), 0.03), (B(19), 0.022), (B(21), 0.022), (B(22), 0.03), (B(26.5), 0.022), (B(37), 0.015), (B(38), 0.03), (B(42), 0.015), (B(46), 0.022), (B(47), 0.03), (B(48), 0.03), (B(49.5), 0.03), (B(51), 0.03)])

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
    let t = film(now); var m = Moment(frame); m.camera = camera.view(t); let shut = B(52)
    glow(&m, t, -1, B(8), Hue.files); glow(&m, t, B(8), B(12), Hue.mac); glow(&m, t, B(12), B(16), Hue.warm); glow(&m, t, B(16), B(24), Hue.files); glow(&m, t, B(24), B(26), Hue.images); glow(&m, t, B(26), B(28), Hue.lilac); glow(&m, t, B(36), B(44), Hue.files); glow(&m, t, B(44), B(48), Hue.warm); glow(&m, t, B(48), shut, Hue.lilac)

    // It noticed.
    let up = clean.spot(238, 52)
    clean.draw(&m, t, on: 0...B(8), pointer: part(t, 1.4, 1.5) * (1 - part(t, B(4) + 0.14, B(4) + 0.26)), press: [B(4)])
    title(&m, "Your Mac is a mess.", t, at: -0.7, until: B(2) - 0.24, x: up.x, y: up.y - 62, size: 78, left: true)
    title(&m, "It noticed.", t, at: B(2) - 0.13, until: B(3) + 0.04, x: up.x, y: up.y - 62, size: 78, left: true)

    // Slow?
    let slowUp = quit.spot(327, 56); quit.draw(&m, t, on: B(7)...(short ? B(11.3) : B(12) + 0.1), pointer: part(t, B(9) + 0.1, B(9) + 0.22) * (1 - part(t, B(10) + 0.12, B(10) + 0.22)), press: [B(10)])
    title(&m, "Slow?", t, at: B(8) - 0.1, until: B(9) + 0.1, x: slowUp.x, y: slowUp.y - 52, size: 96, left: true)

    // 4K
    let photoUp = photo.spot(240, 155); photo.draw(&m, t, on: B(11)...(B(16) + 0.1))
    // Upright, the picture fills the frame in between, so the words come in two parts.
    if tall { title(&m, "4K upscaling.", t, at: B(12) - 0.1, until: sweepFrom - 0.02, x: 0, y: 0, size: 0); title(&m, "On your Mac.", t, at: B(15) - 0.12, until: B(16) - 0.28, x: 0, y: 0, size: 0) }
    else { title(&m, "4K upscaling. On your Mac.", t, at: B(12) - 0.1, x: photoUp.x, y: photoUp.y - 78, size: 118, gap: 0.07, left: true) }

    // Say it once.
    rule.draw(&m, t, on: B(15)...(B(22) + 0.1), pointer: part(t, B(18.3), B(18.6)) * (1 - part(t, B(21) + 0.12, B(21) + 0.22)), press: [B(19), B(21)])
    if tall { title(&m, "Just say it.", t, at: B(16) - 0.06, until: B(18) + 0.02, x: 0, y: 0, size: 0) }
    if t > B(21), t < B(24) + 0.2 {
        title(&m, "It does the rest.", t, at: B(21.8), until: tall ? B(24) - 0.3 : .infinity, x: 500, y: 4110, size: 116, high: -230, wrap: 128)
        let k = spring(t - B(22) + 0.03, 0.42, 0.68), w = 1000.0, h = 1000.0 * 72 / 340, seen = clamp((t - B(22) + 0.03) / 0.1) * (tall ? 1 - part(t, B(24) - 0.3, B(24) - 0.08) : 1), x = 500 + (1 - k) * 420, y = 4335.0
        m.shadow(x: x, y: y + 26, width: w * 0.96, height: h, radius: 46, soft: 44, opacity: seen); m.film(told, at: told.times[0] + 0.3, x: x, y: y, width: w, opacity: seen)
    }

    // The burst
    let shotsUp = shots.spot(236, 52), spaceUp = space.spot(236, 52)
    shots.draw(&m, t, on: (tall ? B(24) - 0.3 : B(23))...B(26), pointer: 1); space.draw(&m, t, on: B(24.6)...(short ? B(24.6) : B(28) + 0.1), pointer: 1 - part(t, B(26.5) + 0.12, B(26.5) + 0.22), press: [B(26.5)])
    title(&m, "Old screenshots.", t, at: B(24) - 0.08, until: B(25.5) - (tall ? 0.34 : 0), x: shotsUp.x, y: shotsUp.y - 66, size: 104, left: true)
    title(&m, "Storage.", t, at: B(25.5) - 0.08, until: B(26.5) + 0.02, x: spaceUp.x, y: spaceUp.y - 66, size: 104, left: true)
    drawWall(&m, t)
    for (k, one) in quickly.enumerated() { let at = quickAt(k), tile = tiles.first { $0.quick == k }!; guard t > at - 0.1, t < at + 0.4 else { continue }
        let seen = part(t, at - 0.06, at + 0.03) * (1 - part(t, k == 7 ? B(32) - 0.03 : at + 0.18, k == 7 ? B(32) + 0.05 : at + 0.3)); m.type(one.2, x: tile.x, y: tile.y + 78, size: 100, opacity: seen, scale: 0.16) }
    title(&m, "100+ tools.", t, at: B(33.75), until: B(36) - 0.42, x: 0, y: -84, size: 190, flat: true, high: -100, wrap: 176); title(&m, "One app.", t, at: B(34.75), until: B(36) - 0.42, x: 0, y: 110, size: 190, flat: true, high: 90, wrap: 176)

    race(&m, t)

    // Organize
    let sortUp = sorted.spot(236, 52); sorted.draw(&m, t, on: B(43)...(short ? B(47.5) : B(48) + 0.1), pointer: part(t, B(45), B(45) + 0.12) * (1 - part(t, B(46) + 0.12, B(46) + 0.22)), press: [B(46)])
    title(&m, "Claude suggests. You decide.", t, at: B(44) - 0.08, until: B(tall ? 45.2 : 45.4), x: sortUp.x, y: sortUp.y - 66, size: 104, gap: 0.11, left: true, wrap: 122)

    if tall { title(&m, "Undo anytime.", t, at: B(47) - 0.06, until: B(48) - 0.34, x: 0, y: 0, size: 0, wrap: 140) }

    // The words
    title(&m, "No subscription.", t, at: B(48) - 0.16, x: 3000, y: 12500, size: 210, gap: 0.09, wrap: 164, here: true); title(&m, "Open source.", t, at: B(49.5) - 0.16, x: 5000, y: 12500, size: 210, gap: 0.09, wrap: 210, here: true); title(&m, "Runs on your Mac.", t, at: B(51) - 0.16, until: shut - 0.06, x: 7000, y: 12500, size: 200, gap: 0.05, wrap: 190, here: true)

    // The end
    if t > shut {
        let s = t - shut, k = spring(s - 0.05, 0.6, 0.72); m.light(x: 0, y: -120, width: 1700, height: 1200, colour: Hue.files * 0.2, strength: part(s, 0, 1.2))
        icon(&m, x: 12000, y: 12340, width: 330, opacity: clamp((s - 0.05) / 0.2), scale: 0.8 + 0.2 * k) { i in spring(s - 0.42 - Double(2 - i) * 0.11, 0.5, 0.62) }
        title(&m, "Pocketknife", t, at: shut + 0.75, x: 12000, y: 12590, size: 130, high: nil); title(&m, "Free and open source.", t, at: shut + 1.5, x: 12000, y: 12706, size: 54, weight: .semibold, colour: quiet, high: nil)
        title(&m, "github.com/emnetu/pocketknife", t, at: shut + 2.2, x: 12000, y: 12810, size: 42, weight: .medium, colour: .init(0.45, 0.68, 1), high: nil)
    }
    return m
}
