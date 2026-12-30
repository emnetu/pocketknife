import Registry
import SwiftUI

/// Small working pictures of what each tool does, all made from the same few things: a photo, a page, a strip of film, a window.
/// Given a real file, the photo is that file.
struct ToolScene: View {
    let tool: Tool
    var look: FileLook?
    var on = false
    static let size = CGSize(width: 200, height: 124)
    @Environment(\.accessibilityReduceMotion) private var still
    #if DEBUG
    static var wake: Animation { Film.slowed(.spring(response: 0.5, dampingFraction: 0.72)) }
    #else
    static let wake = Animation.spring(response: 0.5, dampingFraction: 0.72)
    #endif

    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width / Self.size.width, g.size.height / Self.size.height)
            ZStack {
                Hue.of(tool.id, tool.category).back
                scene.frame(width: Self.size.width, height: Self.size.height).scaleEffect(s)
            }.frame(width: g.size.width, height: g.size.height).clipped()
        }
        .animation(still ? nil : Self.wake, value: on).accessibilityHidden(true)
    }
    var tint: Color { Hue.of(tool.id, tool.category).deep }

    /// Words on the strong colour, which is lighter in dark mode.
    var onTint: Color { Theme.pair(0xFFFFFF, 0x12161D) }
    /// The before, next to an after.
    var faint: Color { Theme.pair(0x000000, 0xFFFFFF).opacity(0.38) }

    // MARK: The kit

    func photo(_ w: Double = 104, _ h: Double = 78, _ subject: Still.Subject = .citrus, radius: Double = 7) -> some View {
        Group { if let look { Image(decorative: look.image, scale: 1).resizable().aspectRatio(contentMode: .fill).frame(width: w, height: h) } else { Still(subject: subject) } }
            .frame(width: w, height: h).clipShape(.rect(cornerRadius: radius, style: .continuous)).overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.white, lineWidth: 2.5)).shadow(color: .black.opacity(0.18), radius: 5, y: 3)
    }
    /// A picture that stays the tool's own, even with a file in hand.
    func still(_ w: Double, _ h: Double, _ subject: Still.Subject, radius: Double = 7) -> some View {
        Still(subject: subject).frame(width: w, height: h).clipShape(.rect(cornerRadius: radius, style: .continuous)).overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.white, lineWidth: 2.5)).shadow(color: .black.opacity(0.18), radius: 5, y: 3)
    }
    func big(_ name: String, _ size: Double, _ color: Color? = nil) -> some View { Image(systemName: name).font(.system(size: size, weight: .bold)).foregroundStyle(color ?? tint) }
    /// A clip that isn't a strip of film: a dark screen with a play button.
    func clip(_ w: Double = 116, _ h: Double = 74, _ color: Color = Color(red: 0.13, green: 0.14, blue: 0.23)) -> some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(color).frame(width: w, height: h).overlay { Image(systemName: "play.fill").font(.system(size: h * 0.36)).foregroundStyle(.white) }.shadow(color: .black.opacity(0.22), radius: 5, y: 3)
    }
    func page(_ w: Double = 62, _ h: Double = 82, _ color: Color? = nil, lines: Int = 5) -> some View {
        VStack(alignment: .leading, spacing: h / 13) {
            Capsule().fill(color ?? tint).frame(width: w * 0.42, height: h / 14)
            ForEach(0..<lines, id: \.self) { i in Capsule().fill(.black.opacity(0.16)).frame(width: w * [0.72, 0.64, 0.72, 0.5, 0.68, 0.4][i % 6], height: h / 24) }
        }
        .padding(w * 0.13).frame(width: w, height: h, alignment: .topLeading).background(.white, in: .rect(cornerRadius: 5, style: .continuous)).compositingGroup().shadow(color: .black.opacity(0.18), radius: 5, y: 3)
    }
    func film(_ w: Double = 116, _ h: Double = 74) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(red: 0.13, green: 0.13, blue: 0.2))
            VStack { holes(w); Spacer(); holes(w) }.padding(.vertical, 4)
            HStack(spacing: 3) { ForEach(0..<2, id: \.self) { i in Still(subject: i == 0 ? .boat : .boatLater).frame(width: w / 2 - 7, height: h - 24).clipShape(.rect(cornerRadius: 3)) } }
        }.frame(width: w, height: h).shadow(color: .black.opacity(0.2), radius: 5, y: 3)
    }
    private func holes(_ w: Double) -> some View { HStack(spacing: 5) { ForEach(0..<Int(w / 11), id: \.self) { _ in RoundedRectangle(cornerRadius: 1).fill(.white.opacity(0.75)).frame(width: 6, height: 4) } } }
    func window(_ w: Double = 104, _ h: Double = 72) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 3) { ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0.opacity(0.85)).frame(width: 5, height: 5) } }
            Capsule().fill(.black.opacity(0.55)).frame(width: w * 0.42, height: 6).padding(.top, 3)
            Capsule().fill(.black.opacity(0.14)).frame(width: w * 0.72, height: 4)
            Capsule().fill(.black.opacity(0.14)).frame(width: w * 0.6, height: 4)
            RoundedRectangle(cornerRadius: 3).fill(tint).frame(width: 30, height: 11).padding(.top, 2)
        }.padding(8).frame(width: w, height: h, alignment: .topLeading).background(.white, in: .rect(cornerRadius: 7, style: .continuous)).compositingGroup().shadow(color: .black.opacity(0.22), radius: 7, y: 4)
    }
    func chip(_ text: String, _ dark: Bool = true) -> some View { Text(text).font(.system(size: 11, weight: .heavy, design: .rounded)).foregroundStyle(dark ? onTint : .black).padding(.horizontal, 8).frame(height: 19).background(dark ? tint : .white, in: .capsule).shadow(color: .black.opacity(0.15), radius: 2, y: 1) }
    func glyph(_ name: String, _ size: Double = 17) -> some View { Image(systemName: name).font(.system(size: size, weight: .bold)).foregroundStyle(.white).frame(width: size * 1.9, height: size * 1.9).background(tint, in: .circle).overlay(Circle().strokeBorder(.white, lineWidth: 2)).shadow(color: .black.opacity(0.2), radius: 3, y: 2) }
    /// Two jaws closing on something, from above and below or from the sides.
    private func press(sideways: Bool = false, @ViewBuilder _ thing: () -> some View) -> some View {
        ZStack {
            thing().rotationEffect(.degrees(sideways ? -90 : 0)).scaleEffect(x: 1.04, y: on ? 0.72 : 0.86)
            ForEach([-1.0, 1], id: \.self) { side in
                VStack(spacing: 0) {
                    RoundedRectangle(cornerRadius: 2).fill(tint.opacity(0.7)).frame(width: 16, height: 26)
                    RoundedRectangle(cornerRadius: 4, style: .continuous).fill(tint).frame(width: 128, height: 12)
                }.rotationEffect(.degrees(side < 0 ? 0 : 180)).offset(y: side * ((on ? 46 : 53) + (sideways ? 14 : 0))).shadow(color: .black.opacity(0.18), radius: 3, y: 2)
            }
        }.rotationEffect(.degrees(sideways ? 90 : 0))
    }
    func corners(_ w: Double, _ h: Double) -> some View {
        ForEach(0..<4, id: \.self) { i in
            Path { p in p.move(to: .init(x: 0, y: 13)); p.addLine(to: .zero); p.addLine(to: .init(x: 13, y: 0)) }.stroke(tint, style: .init(lineWidth: 3.5, lineCap: .round, lineJoin: .round)).frame(width: 13, height: 13)
                .rotationEffect(.degrees([0, 90, 180, 270][i])).offset(x: (i == 0 || i == 3 ? -1 : 1) * w / 2, y: (i < 2 ? -1 : 1) * h / 2)
        }
    }

    // MARK: The scenes

    @ViewBuilder private var scene: some View {
        switch tool.id {
        case "convert-images":
            // One picture, two formats, slipping past each other.
            ZStack {
                photo(128, 92, .pear).mask(alignment: .leading) { Slant(side: -1) }.offset(x: -4, y: on ? 7 : 4)
                photo(128, 92, .pear).mask(alignment: .leading) { Slant(side: 1) }.offset(x: 4, y: on ? -7 : -4)
                chip(look?.format ?? "HEIC", false).offset(x: -36, y: 30); chip(look?.format == "JPEG" ? "PNG" : "JPEG").offset(x: 38, y: -32)
            }
        case "compress-images": press { still(104, 72, .citrus) }
        case "remove-background":
            ZStack {
                Checks(size: 9).frame(width: 128, height: 100).clipShape(.rect(cornerRadius: 8, style: .continuous)).shadow(color: .black.opacity(0.14), radius: 5, y: 3)
                if let look {
                    Image(decorative: look.image, scale: 1).resizable().aspectRatio(contentMode: .fill).frame(width: 128, height: 100).clipped().mask(alignment: .leading) { Rectangle().frame(width: on ? 14 : 48) }.clipShape(.rect(cornerRadius: 8, style: .continuous))
                    if let cut = look.cutout { Image(decorative: cut, scale: 1).resizable().aspectRatio(contentMode: .fill).frame(width: 128, height: 100).clipped().shadow(color: .black.opacity(0.35), radius: on ? 8 : 3, y: on ? 6 : 2) }
                } else {
                    Still(subject: .cactus, alone: true).frame(width: 150, height: 112).shadow(color: .black.opacity(0.35), radius: on ? 8 : 3, y: on ? 6 : 2).scaleEffect(on ? 1.08 : 1).offset(y: -2)
                }
            }
        case "upscale-image":
            // Coarse on one side, sharp on the other. The line slides across as it's worked out.
            ZStack {
                let line = on ? 34.0 : 80
                if look != nil {
                    photo(128, 92).blur(radius: 5).clipShape(.rect(cornerRadius: 7, style: .continuous)); photo(128, 92).mask(alignment: .trailing) { Rectangle().frame(width: 144 - line).padding(-8) }
                } else {
                    Butterfly(blocks: 10).mask(alignment: .leading) { Rectangle().frame(width: line) }
                    Butterfly().mask(alignment: .trailing) { Rectangle().frame(width: 160 - line) }.shadow(color: .black.opacity(0.2), radius: 4, y: 3)
                }
                Capsule().fill(.white).frame(width: 4, height: 116).shadow(color: .black.opacity(0.3), radius: 2).overlay { Circle().fill(.white).frame(width: 20, height: 20).overlay { big("chevron.left.chevron.right", 9) }.shadow(color: .black.opacity(0.25), radius: 2, y: 1).offset(y: 40) }.offset(x: line - 80)
            }.frame(width: 160, height: 116).scaleEffect(0.87)
        case "resize-images":
            // The same shape, dragged in by its corner.
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 4).strokeBorder(tint, style: .init(lineWidth: 2.5, dash: [6, 5])).frame(width: 144, height: 98)
                Group { if look != nil { photo(on ? 66 : 88, on ? 45 : 60) } else { RoundedRectangle(cornerRadius: 4).fill(tint).frame(width: on ? 66 : 88, height: on ? 45 : 60) } }
                    .overlay(alignment: .topTrailing) { Circle().fill(.white).frame(width: 14, height: 14).overlay(Circle().strokeBorder(tint, lineWidth: 3.5)).offset(x: 7, y: -7) }
                Image(systemName: "arrow.down.left").font(.system(size: 22, weight: .heavy)).foregroundStyle(tint).offset(x: 106, y: -62)
            }
        case "rotate-images":
            ZStack {
                big("arrow.clockwise", 98).rotationEffect(.degrees(on ? 90 : 0)).offset(y: -3)
                Group { if look != nil { photo(50, 38) } else { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.white).frame(width: 36, height: 46).overlay { big("arrow.up", 21) }.shadow(color: .black.opacity(0.18), radius: 5, y: 3) } }.rotationEffect(.degrees(on ? 90 : 14)).offset(y: 4)
            }
        case "remove-metadata":
            // A pin lifted off its map.
            ZStack {
                Canvas { c, s in
                    c.fill(Path(CGRect(origin: .zero, size: s)), with: .color(Color(red: 0.93, green: 0.95, blue: 0.9)))
                    c.fill(Path(ellipseIn: CGRect(x: 84, y: -24, width: 90, height: 70)), with: .color(Color(red: 0.6, green: 0.82, blue: 0.95)))
                    c.fill(Path(roundedRect: CGRect(x: 8, y: 52, width: 40, height: 34), cornerRadius: 6), with: .color(Color(red: 0.72, green: 0.87, blue: 0.62)))
                    for (a, b) in [((-5.0, 40.0), (150.0, 62.0)), ((58.0, -5.0), (44.0, 110.0)), ((100.0, 40.0), (112.0, 110.0))] { var p = Path(); p.move(to: .init(x: a.0, y: a.1)); p.addLine(to: .init(x: b.0, y: b.1)); c.stroke(p, with: .color(.white), lineWidth: 9) }
                }.frame(width: 140, height: 96).clipShape(.rect(cornerRadius: 9, style: .continuous)).shadow(color: .black.opacity(0.16), radius: 5, y: 3)
                Ellipse().fill(.black.opacity(0.22)).frame(width: 24, height: 8).offset(y: 25)
                Image(systemName: "mappin.slash").font(.system(size: 58, weight: .bold)).foregroundStyle(Color(red: 0.88, green: 0.25, blue: 0.22)).shadow(color: .white, radius: 2).offset(y: on ? -22 : -6)
            }
        case "blur-faces":
            ZStack {
                photo(118, 100, .face)
                if let look { ForEach(look.faces.indices, id: \.self) { i in Mosaic(tint: tint).frame(width: 34, height: 34).clipShape(.circle).position(look.place(look.faces[i], in: .init(width: 118, height: 100))) }.frame(width: 118, height: 100) }
                else { Mosaic(tint: nil).frame(width: 52, height: 52).clipShape(.circle).offset(y: -9).opacity(on ? 1 : 0.96) }
            }
        case "beautify-screenshot":
            ZStack { Color(red: 0.99, green: 0.76, blue: 0.42).frame(width: 600, height: 300); Circle().fill(Color(red: 0.95, green: 0.42, blue: 0.42)).frame(width: 150).offset(x: 70, y: 50); Circle().fill(Color(red: 1, green: 0.88, blue: 0.62)).frame(width: 110).offset(x: -84, y: -44)
                if look != nil { photo(112, 76).scaleEffect(on ? 1.06 : 1) } else { window(112, 76).scaleEffect(on ? 1.06 : 1) } }
        case "watermark":
            ZStack { photo(146, 100, .night); Text("© You").font(.system(size: 30, weight: .heavy, design: .rounded)).foregroundStyle(.white.opacity(on ? 1 : 0.86)).shadow(color: .black.opacity(0.4), radius: 2).rotationEffect(.degrees(-14)) }
        case "compress-pdf":
            // A weight on a stack of paper.
            ZStack {
                ForEach(0..<5, id: \.self) { i in RoundedRectangle(cornerRadius: 3).fill(i % 2 == 0 ? .white : Color(white: 0.88)).frame(width: 128, height: 9).offset(x: [0.0, 4, -3, 2, -1][i], y: 48 - Double(i) * (on ? 6 : 10)) }.shadow(color: .black.opacity(0.14), radius: 2, y: 1)
                Image(systemName: "scalemass.fill").font(.system(size: 54)).foregroundStyle(tint).shadow(color: .black.opacity(0.2), radius: 4, y: 3).offset(y: on ? -4 : -23)
            }
        case "compress-video": press(sideways: true) { clip(112, 78) }
        case "record-screen":
            ZStack {
                window(132, 88)
                Circle().strokeBorder(tint, lineWidth: 3).frame(width: on ? 46 : 32).offset(x: 28, y: 18)
                Image(systemName: "cursorarrow").font(.system(size: 21, weight: .bold)).foregroundStyle(.black).shadow(color: .white, radius: 1).offset(x: 34, y: 26)
                Circle().fill(.red).frame(width: 15).overlay(Circle().strokeBorder(.white, lineWidth: 2.5)).offset(x: 60, y: -40)
            }
        default: filmAndSound
        }
    }
    /// Two halves of a thing, each with a colour and a name of its own.
    func halves(_ a: String, _ b: String, _ left: Color, _ right: Color) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(left).frame(width: 140, height: 88).mask(alignment: .leading) { Slant(side: -1) }.offset(x: -4, y: on ? 7 : 4)
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(right).frame(width: 140, height: 88).mask(alignment: .leading) { Slant(side: 1) }.offset(x: 4, y: on ? -7 : -4)
            Text(a).font(.system(size: 21, weight: .heavy, design: .rounded)).foregroundStyle(.white).offset(x: -40, y: on ? 7 : 4)
            Text(b).font(.system(size: 21, weight: .heavy, design: .rounded)).foregroundStyle(onTint).offset(x: 40, y: on ? -7 : -4)
        }.shadow(color: .black.opacity(0.2), radius: 5, y: 3)
    }
}

extension Tool {
    /// The ones whose main button goes to a connected provider. Others only show it on the one button that does.
    var asksAI: Bool { ["ask", "organize-mac"].contains(id) }
}

/// Half of something, cut on a slant.
struct Slant: Shape {
    let side: Double
    func path(in r: CGRect) -> Path {
        var p = Path(); let top = r.width * 0.6, foot = r.width * 0.4, far = side < 0 ? -20 : r.width + 20
        p.move(to: .init(x: top, y: -20)); p.addLine(to: .init(x: far, y: -20)); p.addLine(to: .init(x: far, y: r.height + 20)); p.addLine(to: .init(x: foot, y: r.height + 20)); p.closeSubpath(); return p
    }
}
private struct Mosaic: View {
    var tint: Color?
    private let shades = [0.62, 0.74, 0.5, 0.8, 0.68, 0.56, 0.86, 0.6, 0.72, 0.52, 0.78, 0.64, 0.58, 0.82, 0.66, 0.7]
    var body: some View { Canvas { c, s in for i in 0..<16 { let w = s.width / 4, h = s.height / 4; c.fill(Path(CGRect(x: Double(i % 4) * w, y: Double(i / 4) * h, width: w + 0.5, height: h + 0.5)), with: .color(tint.map { $0.opacity(shades[i]) } ?? Color(red: shades[i] + 0.12, green: shades[i] * 0.82, blue: shades[i] * 0.72))) } }.background(.white) }
}

/// The pictures in our pictures. The pears belong to Convert Images, and each of the others has one or two tools of its own.
/// One butterfly, drawn smoothly or in coarse blocks.
struct Butterfly: View {
    var blocks: Double?
    private static let half: [(Path, Color)] = {
        func color(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r, green: g, blue: b) }
        func wing(_ grow: Double) -> Path {
            var p = Path(); p.move(to: .init(x: 80, y: 52)); p.addCurve(to: .init(x: 152, y: 14), control1: .init(x: 92, y: 14), control2: .init(x: 138, y: -4)); p.addCurve(to: .init(x: 84, y: 64), control1: .init(x: 162, y: 44), control2: .init(x: 126, y: 70))
            p.closeSubpath(); p.move(to: .init(x: 82, y: 60)); p.addCurve(to: .init(x: 128, y: 100), control1: .init(x: 122, y: 58), control2: .init(x: 146, y: 78)); p.addCurve(to: .init(x: 82, y: 68), control1: .init(x: 108, y: 120), control2: .init(x: 88, y: 96)); p.closeSubpath()
            return grow == 0 ? p : p.union(p.strokedPath(.init(lineWidth: grow, lineJoin: .round)))
        }
        func dot(_ x: Double, _ y: Double, _ r: Double) -> Path { Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)) }
        return [(wing(9), color(0.16, 0.12, 0.2)), (wing(0), color(0.98, 0.5, 0.12)), (dot(124, 30, 11), color(1, 0.8, 0.28)), (dot(108, 82, 8), color(1, 0.8, 0.28)), (dot(145, 18, 3), .white), (dot(147, 29, 2.4), .white), (dot(126, 98, 2.6), .white)]
    }()
    private static let body: [(Path, Color)] = {
        let dark = Color(red: 0.16, green: 0.12, blue: 0.2)
        var feelers = Path(); for side in [-1.0, 1] { feelers.move(to: .init(x: 80, y: 34)); feelers.addQuadCurve(to: .init(x: 80 + side * 20, y: 8), control: .init(x: 80 + side * 4, y: 14)) }
        return [(feelers.strokedPath(.init(lineWidth: 3, lineCap: .round)), dark), (Path(roundedRect: CGRect(x: 75, y: 30, width: 10, height: 62), cornerRadius: 5), dark)]
    }()
    private static let parts = half + half.map { ($0.0.applying(.init(a: -1, b: 0, c: 0, d: 1, tx: 160, ty: 0)), $0.1) } + body
    var body: some View {
        Canvas { c, _ in
            guard let blocks else { for (path, color) in Self.parts { c.fill(path, with: .color(color)) }; return }
            for x in stride(from: 0.0, to: 160, by: blocks) { for y in stride(from: 0.0, to: 116, by: blocks) {
                let middle = CGPoint(x: x + blocks / 2, y: y + blocks / 2)
                if let color = Self.parts.last(where: { $0.0.contains(middle) })?.1 { c.fill(Path(CGRect(x: x, y: y, width: blocks + 0.4, height: blocks + 0.4)), with: .color(color)) }
            } }
        }.frame(width: 160, height: 116)
    }
}

struct Still: View {
    enum Subject { case pear, face, night, cactus, citrus, fish, flower, boat, boatLater, balloonLow, balloon, balloonHigh }
    var subject = Subject.pear
    var alone = false
    var body: some View {
        Canvas { c, s in
            // Drawn on a 120 by 90 board that always covers the space.
            let k = max(s.width / 120, s.height / 90); c.translateBy(x: (s.width - 120 * k) / 2, y: (s.height - 90 * k) / 2); c.scaleBy(x: k, y: k)
            func fill(_ p: Path, _ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) { c.fill(p, with: .color(Color(red: r, green: g, blue: b, opacity: a))) }
            func oval(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Path { Path(ellipseIn: CGRect(x: x, y: y, width: w, height: h)) }
            if subject == .face {
                fill(Path(CGRect(x: -60, y: -60, width: 240, height: 210)), 0.45, 0.71, 0.88)
                fill(oval(24, 68, 72, 60), 0.96, 0.77, 0.27)
                fill(Path(roundedRect: CGRect(x: 51, y: 54, width: 18, height: 22), cornerRadius: 8), 0.72, 0.46, 0.34)
                fill(oval(34, 10, 52, 54), 0.2, 0.13, 0.13); fill(oval(40, 18, 40, 46), 0.82, 0.56, 0.42)
                var fringe = Path(); fringe.move(to: .init(x: 38, y: 36)); fringe.addQuadCurve(to: .init(x: 82, y: 34), control: .init(x: 56, y: 4)); fringe.addQuadCurve(to: .init(x: 38, y: 36), control: .init(x: 62, y: 22)); fill(fringe, 0.2, 0.13, 0.13)
                fill(oval(49, 38, 4, 5), 0.15, 0.1, 0.1); fill(oval(67, 38, 4, 5), 0.15, 0.1, 0.1)
                var smile = Path(); smile.move(to: .init(x: 53, y: 51)); smile.addQuadCurve(to: .init(x: 67, y: 51), control: .init(x: 60, y: 58)); c.stroke(smile, with: .color(Color(red: 0.55, green: 0.24, blue: 0.22)), style: .init(lineWidth: 2.4, lineCap: .round))
                return
            }
            let all = Path(CGRect(x: -60, y: -60, width: 240, height: 210))
            func shape(_ points: [(Double, Double)]) -> Path { var p = Path(); for (i, at) in points.enumerated() { i == 0 ? p.move(to: .init(x: at.0, y: at.1)) : p.addLine(to: .init(x: at.0, y: at.1)) }; p.closeSubpath(); return p }
            switch subject {
            case .night:
                fill(all, 0.1, 0.14, 0.3)
                for (x, y) in [(14.0, 14.0), (34, 30), (58, 10), (104, 36), (76, 28), (22, 44)] { fill(oval(x, y, 2.4, 2.4), 1, 1, 1, 0.9) }
                fill(oval(82, 8, 20, 20), 0.98, 0.94, 0.78); fill(oval(76, 5, 19, 19), 0.1, 0.14, 0.3)
                fill(shape([(-60, 90), (-20, 58), (34, 26), (62, 54), (84, 38), (180, 96), (180, 160), (-60, 160)]), 0.2, 0.27, 0.48)
                return
            case .citrus:
                fill(all, 0.16, 0.62, 0.62)
                for (x, y, r) in [(46.0, 45.0, 36.0), (106, 82, 32), (104, 8, 20)] {
                    fill(oval(x - r, y - r, r * 2, r * 2), 0.98, 0.56, 0.12); fill(oval(x - r * 0.87, y - r * 0.87, r * 1.74, r * 1.74), 1, 0.93, 0.78)
                    for i in 0..<8 {
                        let a = Double(i) * .pi / 4 + 0.08, b = a + .pi / 4 - 0.16, mid = (a + b) / 2
                        var p = Path(); p.move(to: .init(x: x + cos(mid) * r * 0.1, y: y + sin(mid) * r * 0.1)); p.addLine(to: .init(x: x + cos(a) * r * 0.78, y: y + sin(a) * r * 0.78)); p.addQuadCurve(to: .init(x: x + cos(b) * r * 0.78, y: y + sin(b) * r * 0.78), control: .init(x: x + cos(mid) * r * 0.92, y: y + sin(mid) * r * 0.92)); p.closeSubpath()
                        fill(p, 1, 0.66, 0.2)
                    }
                }
                return
            case .fish:
                fill(all, 0.09, 0.36, 0.52)
                for (x, y, r) in [(98.0, 22.0, 5.0), (106, 10, 3.5), (92, 8, 2.5)] { c.stroke(oval(x - r, y - r, r * 2, r * 2), with: .color(.white.opacity(0.75)), lineWidth: 1.8) }
                fill(shape([(36, 47), (6, 24), (12, 47), (6, 70)]), 0.95, 0.42, 0.14); fill(shape([(52, 28), (74, 14), (78, 30)]), 0.95, 0.42, 0.14); fill(oval(28, 24, 70, 46), 1, 0.56, 0.18)
                var bands = c; bands.clip(to: oval(28, 24, 70, 46)); for x in [46.0, 70] { bands.fill(Path(roundedRect: CGRect(x: x, y: 18, width: 9, height: 60), cornerRadius: 4), with: .color(.white)) }
                fill(oval(83, 38, 8, 8), 1, 1, 1); fill(oval(85.5, 40, 4.5, 4.5), 0.08, 0.1, 0.16)
                return
            case .flower:
                fill(all, 0.95, 0.42, 0.52)
                for i in 0..<10 { let a = Double(i) * .pi / 5; fill(oval(-9, -40, 18, 32).applying(CGAffineTransform(translationX: 60, y: 46).rotated(by: a)), 1, 1, 1) }
                fill(oval(46, 32, 28, 28), 1, 0.79, 0.2)
                return
            case .boat, .boatLater:
                let x = subject == .boat ? 44.0 : 78
                fill(all, 1, 0.85, 0.62); fill(Path(CGRect(x: -60, y: 62, width: 240, height: 100)), 0.16, 0.47, 0.66)
                fill(shape([(x - 3, 8), (x - 3, 52), (x - 30, 52)]), 1, 1, 1); fill(shape([(x + 2, 16), (x + 2, 52), (x + 24, 52)]), 0.93, 0.36, 0.3)
                fill(shape([(x - 32, 56), (x + 30, 56), (x + 20, 72), (x - 22, 72)]), 0.2, 0.24, 0.4)
                for (a, b) in [(4.0, 80.0), (62, 84), (96, 76)] { fill(Path(roundedRect: CGRect(x: a, y: b, width: 20, height: 2.6), cornerRadius: 1.3), 1, 1, 1, 0.5) }
                return
            case .balloonLow, .balloon, .balloonHigh:
                let y = subject == .balloonLow ? 22.0 : subject == .balloon ? 8 : -8, x = 60.0
                fill(all, 0.5, 0.78, 0.96)
                for (a, b) in [(8.0, 58.0), (86, 26)] { fill(Path(roundedRect: CGRect(x: a, y: b, width: 30, height: 10), cornerRadius: 5), 1, 1, 1, 0.9); fill(oval(a + 7, b - 7, 15, 15), 1, 1, 1, 0.9) }
                fill(shape([(x - 17, y + 40), (x + 17, y + 40), (x + 6, y + 60), (x - 6, y + 60)]), 0.72, 0.18, 0.28); fill(oval(x - 26, y, 52, 52), 0.93, 0.28, 0.33)
                fill(oval(x - 15, y, 30, 52), 1, 0.82, 0.3); fill(oval(x - 6, y, 12, 52), 0.93, 0.28, 0.33); fill(Path(roundedRect: CGRect(x: x - 7, y: y + 63, width: 14, height: 11), cornerRadius: 2.5), 0.5, 0.31, 0.18)
                return
            default: break
            }
            if subject == .cactus {
                if !alone { fill(Path(CGRect(x: -60, y: -60, width: 240, height: 210)), 1, 0.8, 0.5); fill(Path(CGRect(x: -60, y: 70, width: 240, height: 90)), 0.92, 0.5, 0.4) }
                func limb(_ r: CGRect, _ round: Double) { fill(Path(roundedRect: r, cornerRadius: round), 0.22, 0.6, 0.4) }
                limb(CGRect(x: 49, y: 8, width: 22, height: 58), 11); limb(CGRect(x: 30, y: 26, width: 11, height: 22), 5.5); limb(CGRect(x: 30, y: 40, width: 26, height: 10), 5); limb(CGRect(x: 80, y: 18, width: 11, height: 24), 5.5); limb(CGRect(x: 64, y: 33, width: 27, height: 10), 5)
                for (x, y) in [(56.0, 18.0), (63, 26), (56, 34), (63, 42), (57, 50)] { fill(Path(roundedRect: CGRect(x: x, y: y, width: 1.8, height: 5), cornerRadius: 0.9), 0.85, 0.96, 0.8) }
                fill(oval(54, 2, 12, 11), 0.95, 0.38, 0.52); fill(oval(58, 5, 4, 4), 1, 0.85, 0.4)
                var pot = Path(); pot.move(to: .init(x: 40, y: 62)); pot.addLine(to: .init(x: 80, y: 62)); pot.addLine(to: .init(x: 75, y: 87)); pot.addLine(to: .init(x: 45, y: 87)); pot.closeSubpath(); fill(pot, 0.85, 0.42, 0.28)
                fill(Path(roundedRect: CGRect(x: 37, y: 58, width: 46, height: 9), cornerRadius: 2.5), 0.93, 0.52, 0.36)
                return
            }
            let slide = 0.0
            if !alone {
                fill(Path(CGRect(x: -60, y: -60, width: 240, height: 210)), 0.98, 0.72, 0.6)
                fill(oval(74, -20, 64, 64), 1, 0.83, 0.72)
                fill(Path(CGRect(x: -60, y: 62, width: 240, height: 90)), 0.36, 0.45, 0.72)
                fill(oval(24 + slide, 71, 78, 12), 0.2, 0.26, 0.5, 0.5)
            }
            func pear(_ x: Double, _ y: Double, _ k: Double, _ body: (Double, Double, Double), _ light: (Double, Double, Double)) {
                var p = Path()
                p.move(to: .init(x: 0, y: -28)); p.addCurve(to: .init(x: 19, y: 12), control1: .init(x: 13, y: -28), control2: .init(x: 9, y: -8)); p.addCurve(to: .init(x: 0, y: 30), control1: .init(x: 25, y: 24), control2: .init(x: 12, y: 30))
                p.addCurve(to: .init(x: -19, y: 12), control1: .init(x: -12, y: 30), control2: .init(x: -25, y: 24)); p.addCurve(to: .init(x: 0, y: -28), control1: .init(x: -9, y: -8), control2: .init(x: -13, y: -28))
                let t = CGAffineTransform(translationX: x, y: y).scaledBy(x: k, y: k)
                var stem = Path(); stem.move(to: .init(x: 0, y: -26)); stem.addQuadCurve(to: .init(x: 5, y: -38), control: .init(x: 0, y: -34)); c.stroke(stem.applying(t), with: .color(Color(red: 0.36, green: 0.23, blue: 0.16)), style: .init(lineWidth: 3 * k, lineCap: .round))
                fill(p.applying(t), body.0, body.1, body.2); fill(oval(-13, 0, 10, 17).applying(t), light.0, light.1, light.2, 0.8)
            }
            pear(80 + slide, 52, 0.8, (0.86, 0.32, 0.27), (0.96, 0.53, 0.44)); pear(50 + slide, 46, 1.05, (0.75, 0.8, 0.26), (0.9, 0.92, 0.55))
            var leaf = Path(); leaf.move(to: .init(x: 54 + slide, y: 8)); leaf.addQuadCurve(to: .init(x: 80 + slide, y: 6), control: .init(x: 66 + slide, y: -5)); leaf.addQuadCurve(to: .init(x: 54 + slide, y: 8), control: .init(x: 68 + slide, y: 16)); fill(leaf, 0.2, 0.55, 0.33)
        }
    }
}
