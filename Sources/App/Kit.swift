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
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width / Self.size.width, g.size.height / Self.size.height)
            ZStack {
                Theme.color(tool.category).opacity(scheme == .dark ? 0.24 : 0.16)
                scene.frame(width: Self.size.width, height: Self.size.height).scaleEffect(s)
            }.frame(width: g.size.width, height: g.size.height).clipped()
        }
        .animation(still ? nil : .spring(response: 0.5, dampingFraction: 0.72), value: on).accessibilityHidden(true)
    }
    var tint: Color { Theme.color(tool.category) }

    // MARK: The kit

    func photo(_ w: Double = 104, _ h: Double = 78, _ subject: Still.Subject = .pear, radius: Double = 7) -> some View {
        Group { if let look { Image(decorative: look.image, scale: 1).resizable().aspectRatio(contentMode: .fill).frame(width: w, height: h) } else { Still(subject: subject) } }
            .frame(width: w, height: h).clipShape(.rect(cornerRadius: radius, style: .continuous)).overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.white, lineWidth: 2.5)).shadow(color: .black.opacity(0.18), radius: 5, y: 3)
    }
    func page(_ w: Double = 62, _ h: Double = 82, _ color: Color? = nil, lines: Int = 5) -> some View {
        VStack(alignment: .leading, spacing: h / 13) {
            Capsule().fill(color ?? tint).frame(width: w * 0.42, height: h / 14)
            ForEach(0..<lines, id: \.self) { i in Capsule().fill(.black.opacity(0.16)).frame(width: w * [0.72, 0.64, 0.72, 0.5, 0.68, 0.4][i % 6], height: h / 24) }
        }
        .padding(w * 0.13).frame(width: w, height: h, alignment: .topLeading).background(.white, in: .rect(cornerRadius: 5, style: .continuous)).shadow(color: .black.opacity(0.18), radius: 5, y: 3)
    }
    func film(_ w: Double = 116, _ h: Double = 74) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(red: 0.13, green: 0.13, blue: 0.2))
            VStack { holes(w); Spacer(); holes(w) }.padding(.vertical, 4)
            HStack(spacing: 3) { ForEach(0..<2, id: \.self) { i in Still(subject: i == 0 ? .pear : .pearMoved).frame(width: w / 2 - 7, height: h - 24).clipShape(.rect(cornerRadius: 3)) } }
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
        }.padding(8).frame(width: w, height: h, alignment: .topLeading).background(.white, in: .rect(cornerRadius: 7, style: .continuous)).shadow(color: .black.opacity(0.22), radius: 7, y: 4)
    }
    func chip(_ text: String, _ dark: Bool = true) -> some View { Text(text).font(.system(size: 11, weight: .heavy, design: .rounded)).foregroundStyle(dark ? .white : .black).padding(.horizontal, 8).frame(height: 19).background(dark ? tint : .white, in: .capsule).shadow(color: .black.opacity(0.15), radius: 2, y: 1) }
    func glyph(_ name: String, _ size: Double = 17) -> some View { Image(systemName: name).font(.system(size: size, weight: .bold)).foregroundStyle(.white).frame(width: size * 1.9, height: size * 1.9).background(tint, in: .circle).overlay(Circle().strokeBorder(.white, lineWidth: 2)).shadow(color: .black.opacity(0.2), radius: 3, y: 2) }
    /// Two jaws closing on something. Every tool that makes a file smaller shares it.
    private func press(@ViewBuilder _ thing: () -> some View) -> some View {
        ZStack {
            thing().scaleEffect(x: 1.04, y: on ? 0.72 : 0.86)
            ForEach([-1.0, 1], id: \.self) { side in
                VStack(spacing: 0) {
                    RoundedRectangle(cornerRadius: 2).fill(tint.opacity(0.7)).frame(width: 16, height: 26)
                    RoundedRectangle(cornerRadius: 4, style: .continuous).fill(tint).frame(width: 128, height: 12)
                }.rotationEffect(.degrees(side < 0 ? 0 : 180)).offset(y: side * (on ? 46 : 53)).shadow(color: .black.opacity(0.18), radius: 3, y: 2)
            }
        }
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
                photo(128, 92).mask(alignment: .leading) { Slant(side: -1) }.offset(x: -4, y: on ? 7 : 4)
                photo(128, 92).mask(alignment: .leading) { Slant(side: 1) }.offset(x: 4, y: on ? -7 : -4)
                chip(look?.format ?? "HEIC", false).offset(x: -36, y: 30); chip(look?.format == "JPEG" ? "PNG" : "JPEG").offset(x: 38, y: -32)
            }
        case "compress-images": press { photo(100, 76) }
        case "remove-background":
            ZStack {
                Checks(size: 8).frame(width: 128, height: 94).clipShape(.rect(cornerRadius: 8, style: .continuous)).shadow(color: .black.opacity(0.14), radius: 5, y: 3)
                Group { if let look { Image(decorative: look.image, scale: 1).resizable().aspectRatio(contentMode: .fill) } else { Still(subject: .pear) } }.frame(width: 128, height: 94).clipped().mask(alignment: .leading) { Rectangle().frame(width: on ? 14 : 48) }.clipShape(.rect(cornerRadius: 8, style: .continuous))
                Group { if let cut = look?.cutout { Image(decorative: cut, scale: 1).resizable().aspectRatio(contentMode: .fill) } else if look == nil { Still(subject: .pear, alone: true) } }.frame(width: 128, height: 94).clipped().shadow(color: .black.opacity(0.35), radius: on ? 8 : 3, y: on ? 6 : 2).scaleEffect(on ? 1.05 : 1)
            }
        case "resize-images":
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(tint.opacity(0.75), style: .init(lineWidth: 2.5, dash: [6, 5])).frame(width: 136, height: 98)
                photo(on ? 56 : 74, on ? 42 : 56)
                Image(systemName: "arrow.down.left").font(.system(size: 21, weight: .heavy)).foregroundStyle(tint).offset(x: 92, y: -56)
            }
        case "rotate-images":
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.white.opacity(0.55)).frame(width: 104, height: 72)
                photo(104, 72).rotationEffect(.degrees(on ? 90 : 24))
                Image(systemName: "arrow.clockwise").font(.system(size: 22, weight: .heavy)).foregroundStyle(tint).offset(x: 78, y: -34)
            }
        case "remove-metadata":
            ZStack {
                photo(104, 78).rotationEffect(.degrees(-4)).offset(x: -24)
                HStack(spacing: 6) {
                    Circle().fill(tint.opacity(0.3)).frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(["mappin", "camera.fill", "calendar"], id: \.self) { name in HStack(spacing: 5) { Image(systemName: name).font(.system(size: 9, weight: .bold)).foregroundStyle(tint).frame(width: 11); Capsule().fill(.black.opacity(0.18)).frame(width: 25, height: 4) } }
                    }
                }.padding(9).background(.white, in: .rect(cornerRadius: 8, style: .continuous)).shadow(color: .black.opacity(0.2), radius: 5, y: 3)
                    .rotationEffect(.degrees(on ? 26 : 9), anchor: .topLeading).offset(x: on ? 70 : 56, y: on ? 20 : 10)
            }
        case "blur-faces":
            ZStack {
                photo(118, 92, .face)
                if let look { ForEach(look.faces.indices, id: \.self) { i in Mosaic(tint: tint).frame(width: 34, height: 34).clipShape(.circle).position(look.place(look.faces[i], in: .init(width: 118, height: 92))) }.frame(width: 118, height: 92) }
                else { Mosaic(tint: nil).frame(width: 46, height: 46).clipShape(.circle).offset(y: -9).opacity(on ? 1 : 0.96) }
            }
        case "beautify-screenshot":
            ZStack { Color(red: 0.99, green: 0.76, blue: 0.42).frame(width: 600, height: 300); Circle().fill(Color(red: 0.95, green: 0.42, blue: 0.42)).frame(width: 150).offset(x: 70, y: 50); Circle().fill(Color(red: 1, green: 0.88, blue: 0.62)).frame(width: 110).offset(x: -84, y: -44)
                if look != nil { photo(112, 76).scaleEffect(on ? 1.06 : 1) } else { window(112, 76).scaleEffect(on ? 1.06 : 1) } }
        case "watermark":
            ZStack { photo(132, 96); Text("© You").font(.system(size: 21, weight: .heavy, design: .rounded)).foregroundStyle(.white.opacity(on ? 0.95 : 0.8)).shadow(color: .black.opacity(0.4), radius: 2).rotationEffect(.degrees(-16)) }
        case "extract-text":
            ZStack {
                if look != nil { photo(116, 90) } else { page(96, 92, lines: 5) }
                RoundedRectangle(cornerRadius: 3).fill(tint.opacity(0.35)).frame(width: on ? 78 : 50, height: 13).offset(x: on ? 0 : -14, y: 4)
                corners(on ? 124 : 134, on ? 102 : 108); glyph("character.cursor.ibeam", 13).offset(x: 58, y: 40)
            }
        case "images-to-pdf": ZStack { page(74, 96, lines: 0).offset(x: 26); photo(56, 42).rotationEffect(.degrees(on ? 0 : -10)).offset(x: on ? 26 : -44, y: -20); photo(56, 42).rotationEffect(.degrees(on ? 0 : 7)).offset(x: on ? 26 : -32, y: 26); chip("PDF").offset(x: 52, y: 42) }
        case "scan-document": ZStack { page(74, 94).rotation3DEffect(.degrees(on ? 0 : 34), axis: (1, 0.2, 0)).rotationEffect(.degrees(on ? 0 : -9)); corners(118, 104) }
        case "merge-pdfs": ZStack { page().rotationEffect(.degrees(on ? 0 : -9)).offset(x: on ? -10 : -36); page(62, 82, Color(red: 0.85, green: 0.3, blue: 0.3)).rotationEffect(.degrees(on ? 0 : 9)).offset(x: on ? 10 : 36); page(62, 82, .black.opacity(0.6)); glyph("plus", 14).offset(y: 44) }
        case "split-pdf": ZStack { page(70, 88).mask(alignment: .top) { Rectangle().frame(height: 44) }.offset(x: on ? -8 : -3, y: on ? -9 : -4); page(70, 88).mask(alignment: .bottom) { Rectangle().frame(height: 44) }.offset(x: on ? 8 : 3, y: on ? 9 : 4).rotationEffect(.degrees(3)); glyph("scissors", 14).offset(x: -50) }
        case "compress-pdf": press { page(66, 84) }
        case "pdf-to-images": ZStack { page(60, 78).rotationEffect(.degrees(-8)).offset(x: -44, y: 0); photo(74, 56).rotationEffect(.degrees(6)).offset(x: 34, y: 10); photo(74, 56).rotationEffect(.degrees(-3)).offset(x: 24, y: -8) }
        case "compress-video": press { film(112, 76) }
        case "convert-video": ZStack { film(132, 84); chip("MOV", false).offset(x: -42, y: 40); chip("MP4").offset(x: 44, y: -40) }
        case "video-to-gif": ZStack { film(96, 70).rotationEffect(.degrees(-3)); Circle().trim(from: 0.08, to: 0.92).stroke(tint, style: .init(lineWidth: 5, lineCap: .round)).frame(width: 112, height: 112).rotationEffect(.degrees(on ? 270 : -90)); chip("GIF").offset(y: 44) }
        case "record-screen":
            ZStack {
                window(132, 88)
                Circle().strokeBorder(tint, lineWidth: 3).frame(width: on ? 46 : 32).offset(x: 28, y: 18)
                Image(systemName: "cursorarrow").font(.system(size: 21, weight: .bold)).foregroundStyle(.black).shadow(color: .white, radius: 1).offset(x: 34, y: 26)
                Circle().fill(.red).frame(width: 15).overlay(Circle().strokeBorder(.white, lineWidth: 2.5)).offset(x: 60, y: -40)
            }
        case "zip": ZStack { page(48, 62, Color(red: 0.85, green: 0.3, blue: 0.3)).rotationEffect(.degrees(-12)).offset(x: -42, y: on ? 6 : -10); photo(58, 44).rotationEffect(.degrees(10)).offset(x: 40, y: on ? 6 : -14); RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint).frame(width: 118, height: 58).offset(y: 30).shadow(color: .black.opacity(0.2), radius: 5, y: 3); VStack(spacing: 2) { ForEach(0..<7, id: \.self) { i in RoundedRectangle(cornerRadius: 1).fill(.white).frame(width: 8, height: 4).offset(x: i % 2 == 0 ? -4 : 4) } }.offset(y: 30) }
        default: filmAndSound
        }
    }
}

/// Half of something, cut on a slant.
private struct Slant: Shape {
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

/// The picture in our pictures: two pears on a table, or someone who doesn't exist.
struct Still: View {
    enum Subject { case pear, pearMoved, face }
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
            let slide = subject == .pearMoved ? 16.0 : 0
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
