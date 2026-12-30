import Core
import Registry
import SwiftUI

/// Before on the left of the seam, after on the right. The seam follows the pointer.
struct Compare: View {
    let before: Picture
    var after: Picture?
    /// How much of the picture, from the left, still shows the original.
    @Binding var seam: Double
    var leading: String?
    var trailing: String?
    var stale = false
    /// While it runs or once it's done, the seam isn't for dragging.
    var held = false
    @State private var close = false
    @State private var spot = UnitPoint.center
    @State private var over = false
    @Environment(\.accessibilityReduceMotion) private var still

    /// Turned, cropped or padded pictures can't share a seam, so the result is shown whole.
    private var lines: Bool { guard let after else { return false }; return abs(after.pixels.width / after.pixels.height - before.pixels.width / before.pixels.height) < 0.01 }

    var body: some View {
        GeometryReader { space in
            let shown = lines || after == nil ? before : seam > 0.98 ? before : after!, fit = Self.fit(shown.pixels, in: space.size)
            ZStack {
                if let after {
                    if after.isClear { Checks() }
                    layer(after, fit)
                    if lines { layer(before, fit).mask(alignment: .leading) { Rectangle().frame(width: fit.width * seam) } }
                    else if seam > 0.98 { layer(before, fit) }
                } else { layer(before, fit) }
            }
            .frame(width: fit.width, height: fit.height).clipShape(.rect(cornerRadius: 10, style: .continuous))
            .overlay(alignment: .bottomLeading) { if let leading, !lines || seam > 0.16 { tag(leading) } }
            .overlay(alignment: .bottomTrailing) { if let trailing, after != nil, !lines || seam < 0.84 { tag(trailing).opacity(stale ? 0.45 : 1) } }
            .overlay(alignment: .leading) { if lines, seam > 0, seam < 1 { handle.offset(x: fit.width * seam - 17) } }
            .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 0.5) }
            .shadow(color: .black.opacity(0.22), radius: 22, y: 10)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { if lines, !held { seam = min(1, max(0, $0.location.x / fit.width)) } }, including: held ? .none : .all)
            .onContinuousHover { if case .active(let p) = $0 { spot = .init(x: p.x / fit.width, y: p.y / fit.height); over = true } else { over = false } }
            .overlay(alignment: .topTrailing) {
                if shown.isReal, shown.pixels.width > fit.width * 1.5, over || close {
                    Button { withAnimation(still ? nil : Theme.quick) { close.toggle() } } label: { Label(close ? "Fit" : "Actual size", systemImage: close ? "minus.magnifyingglass" : "plus.magnifyingglass").font(.system(size: 11.5, weight: .medium)).padding(.horizontal, 10).frame(height: 26).background(.regularMaterial, in: .capsule) }.buttonStyle(.plain).padding(10)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Before and after").accessibilityValue("\(Int(seam * 100))% original")
        .accessibilityAdjustableAction { seam = min(1, max(0, seam + ($0 == .increment ? 0.1 : -0.1))) }
    }

    private func layer(_ picture: Picture, _ fit: CGSize) -> some View {
        // Close up, one pixel of the file is one point on screen, and moving the pointer looks around.
        let zoom = close ? max(1, picture.pixels.width / fit.width / 2) : 1
        return Image(decorative: picture.image, scale: 1).resizable().interpolation(.high).frame(width: fit.width, height: fit.height).scaleEffect(zoom, anchor: spot).frame(width: fit.width, height: fit.height).clipped()
    }
    private var handle: some View {
        ZStack {
            Rectangle().fill(.white).frame(width: 2)
            Circle().fill(.white).frame(width: 34, height: 34).overlay { Image(systemName: "chevron.left.chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(.black.opacity(0.65)) }.opacity(held ? 0 : 1)
        }.frame(width: 34).shadow(color: .black.opacity(0.35), radius: 4, y: 1).allowsHitTesting(false)
    }
    private func tag(_ text: String) -> some View { Text(text).font(.system(size: 11.5, weight: .semibold)).monospacedDigit().padding(.horizontal, 10).frame(height: 24).background(.regularMaterial, in: .capsule).padding(10).allowsHitTesting(false) }
    static func fit(_ size: CGSize, in space: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0, space.width > 0, space.height > 0 else { return .init(width: 1, height: 1) }
        let s = min(space.width / size.width, space.height / size.height, 2); return .init(width: size.width * s, height: size.height * s)
    }
}

/// What's behind a see-through picture.
struct Checks: View {
    var size = 9.0
    var body: some View {
        Canvas { c, s in
            c.fill(Path(CGRect(origin: .zero, size: s)), with: .color(Theme.pair(0xFFFFFF, 0x3A3A3E)))
            for (j, y) in stride(from: 0.0, to: s.height, by: size).enumerated() { for (i, x) in stride(from: 0.0, to: s.width, by: size).enumerated() where (i + j) % 2 == 0 { c.fill(Path(CGRect(x: x, y: y, width: size, height: size)), with: .color(Theme.pair(0xE6E6EA, 0x2F2F33))) } }
        }
    }
}

/// The light on the page. It comes from the file in hand, or from the kind of work.
struct Wash: View {
    /// The file's own colour, when it has one worth using.
    var glow: Color?
    var hue: Color?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ZStack {
            Theme.page
            if let color = glow ?? hue {
                // Strongest behind the title, gone before the foot of the page, so what's on it stays clean.
                let dark = scheme == .dark
                LinearGradient(stops: [.init(color: color.opacity(dark ? 0.2 : 0.24), location: 0), .init(color: color.opacity(dark ? 0.07 : 0.11), location: 0.3), .init(color: color.opacity(dark ? 0 : 0.04), location: 0.8)], startPoint: .top, endPoint: .bottom)
            }
        }.ignoresSafeArea().accessibilityHidden(true)
    }
}
extension View {
    /// The coloured page, running up behind the title.
    func paper(_ hue: Color?, glow: Color? = nil) -> some View { background(Wash(glow: glow, hue: hue)).toolbarBackground(.hidden, for: .windowToolbar) }
}
