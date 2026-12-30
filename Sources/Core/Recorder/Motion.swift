import Foundation

/// Where the view and the pointer are at every moment, worked out once for the whole recording so preview and export match exactly.
public struct Motion: Sendable {
    /// The picture grows around one point that stays put, given as 0 to 1 across it from the top left. Any point inside keeps the picture covering its place.
    public struct View: Equatable, Sendable { public var zoom: Double, x: Double, y: Double }
    static let rate = 120.0
    private let views: [View], pointer: [SIMD2<Double>]
    let clicks: [PointerLog.Point]

    /// Two springs in a row, neither of which overshoots: the first softens the start, so movement builds up as well as dying away.
    private struct Spring {
        var value: Double, speed = 0.0, lead: Double, leadSpeed = 0.0
        init(value: Double) { self.value = value; lead = value }
        mutating func step(to target: Double, stiffness w: Double) {
            let dt = 1 / Motion.rate
            leadSpeed += (w * w * (target - lead) - 2 * w * leadSpeed) * dt; lead += leadSpeed * dt
            speed += (w * w * (lead - value) - 2 * w * speed) * dt; value += speed * dt
        }
    }

    public init(log: PointerLog, zooms: [Zoom], length: Double) {
        let count = max(2, Int((length * Self.rate).rounded(.up)) + 1)
        let moves = (log.moves + log.clicks).sorted { $0.t < $1.t }
        clicks = log.clicks
        var raw = [SIMD2<Double>](repeating: .init(0.5, 0.5), count: count), at = 0
        for i in 0..<count {
            let t = Double(i) / Self.rate
            while at + 1 < moves.count, moves[at + 1].t <= t { at += 1 }
            guard !moves.isEmpty else { continue }
            let a = moves[at], b = moves[min(at + 1, moves.count - 1)]
            let part = b.t > a.t ? min(1, max(0, (t - a.t) / (b.t - a.t))) : 0
            raw[i] = .init(a.x + (b.x - a.x) * part, a.y + (b.y - a.y) * part)
        }
        // Average over 1/12 of a second, centred, so hand jitter goes but the pointer never lags behind the real one.
        let reach = Int(Self.rate / 24)
        var smooth = raw
        for i in 0..<count {
            let low = max(0, i - reach), high = min(count - 1, i + reach), r = min(i - low, high - i)
            var sum = SIMD2<Double>.zero
            for j in (i - r)...(i + r) { sum += raw[j] }
            smooth[i] = sum / Double(2 * r + 1)
        }
        // It has to be exactly on target when it clicks.
        for click in log.clicks {
            let centre = Int(click.t * Self.rate), span = Int(Self.rate / 10)
            guard centre >= 0, centre < count else { continue }
            let miss = SIMD2(click.x, click.y) - smooth[centre]
            for j in max(0, centre - span)...min(count - 1, centre + span) { smooth[j] += miss * (0.5 + 0.5 * cos(Double(j - centre) / Double(span) * .pi)) }
        }
        pointer = smooth

        var zoom = Spring(value: 0), x = Spring(value: 0.5), y = Spring(value: 0.5), result: [View] = []
        result.reserveCapacity(count)
        let ordered = zooms.sorted { $0.start < $1.start }
        var anchor = SIMD2(0.5, 0.5)
        for i in 0..<count {
            let t = Double(i) / Self.rate
            if let now = ordered.last(where: { $0.start <= t && t < $0.end }), now.scale > 1 {
                // Head for the next stop a little early, so the view has settled by the time of the click.
                let stop = now.stops.last { $0.t - 0.6 <= t } ?? now.stops.first
                var focus = stop.map { SIMD2($0.x, $0.y) } ?? .init(0.5, 0.5)
                // If the pointer wanders off the edge of the zoomed view, follow it.
                let reach = 0.42 / now.scale, p = smooth[i]
                if stop.map({ t > $0.t }) ?? true, (0...1).contains(p.x), (0...1).contains(p.y) {
                    focus.x = min(max(focus.x, p.x - reach), p.x + reach); focus.y = min(max(focus.y, p.y - reach), p.y + reach)
                }
                // The anchor that puts the focus in the middle once the zoom is complete, or as near as the edges allow.
                func place(_ f: Double) -> Double { min(1, max(0, (f * now.scale - 0.5) / (now.scale - 1))) }
                anchor = .init(place(focus.x), place(focus.y))
                if zoom.value < 0.0005 { x = Spring(value: anchor.x); y = Spring(value: anchor.y) }
                zoom.step(to: log2(now.scale), stiffness: 16)
            } else { zoom.step(to: 0, stiffness: 12) }
            x.step(to: anchor.x, stiffness: 13); y.step(to: anchor.y, stiffness: 13)
            result.append(View(zoom: exp2(max(0, zoom.value)), x: min(1, max(0, x.value)), y: min(1, max(0, y.value))))
        }
        views = result
    }

    private func spot(_ t: Double, _ count: Int) -> (Int, Int, Double) {
        let at = min(max(0, t * Self.rate), Double(count - 1)), low = Int(at)
        return (low, min(low + 1, count - 1), at - Double(low))
    }
    public func view(at t: Double) -> View {
        let (a, b, part) = spot(t, views.count), p = views[a], q = views[b]
        return View(zoom: p.zoom + (q.zoom - p.zoom) * part, x: p.x + (q.x - p.x) * part, y: p.y + (q.y - p.y) * part)
    }
    public func pointer(at t: Double) -> SIMD2<Double> { let (a, b, part) = spot(t, pointer.count); return pointer[a] + (pointer[b] - pointer[a]) * part }
    /// 0 to 1 through the ripple of the latest click, or nil between clicks.
    public func ripple(at t: Double) -> (progress: Double, click: PointerLog.Point)? {
        clicks.last { $0.t <= t && t < $0.t + 0.5 }.map { ((t - $0.t) / 0.5, $0) }
    }
}
