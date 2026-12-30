import AppKit
import Registry
import SwiftUI

/// A blade pointing up from its pivot at the bottom: straight spine, curved belly.
struct Blade: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path(); let w = r.width, h = r.height
        p.move(to: .init(x: 0, y: h)); p.addLine(to: .init(x: 0, y: w * 0.35)); p.addQuadCurve(to: .init(x: w * 0.16, y: 0), control: .init(x: 0, y: w * 0.06))
        p.addCurve(to: .init(x: w, y: h * 0.52), control1: .init(x: w * 0.62, y: h * 0.06), control2: .init(x: w, y: h * 0.26)); p.addLine(to: .init(x: w, y: h)); p.closeSubpath()
        return p
    }
}

/// The mark: one handle, and a blade for video, for pictures and for documents. Drawn on a square of 640.
struct Knife: View {
    /// One flat colour with the parts cut apart, for the menu bar.
    var flat = false
    private let pivot = CGPoint(x: 400, y: 380)
    var body: some View {
        ZStack {
            blade(0xFFA550, 0xF07A14, 72, 265, 92); blade(0x2CC4B1, 0x0F9585, 24, 315, 98); blade(0x7B7BFA, 0x5252DC, -24, 350, 104)
            handle
        }.compositingGroup().frame(width: 640, height: 640)
    }
    private func blade(_ top: UInt32, _ bottom: UInt32, _ turn: Double, _ length: Double, _ width: Double) -> some View {
        ZStack {
            if flat { Blade().stroke(.black, lineWidth: 60).blendMode(.destinationOut) }
            Blade().fill(flat ? AnyShapeStyle(.black) : AnyShapeStyle(Self.tone(top, bottom)))
        }
        .frame(width: width, height: length).shadow(color: .black.opacity(flat ? 0 : 0.18), radius: 12, y: 6)
        .rotationEffect(.degrees(turn), anchor: .bottom).position(x: pivot.x, y: pivot.y - length / 2)
    }
    private var handle: some View {
        ZStack {
            if flat { Capsule().stroke(.black, lineWidth: 76).blendMode(.destinationOut) }
            Capsule().fill(flat ? AnyShapeStyle(.black) : AnyShapeStyle(Self.tone(0x3F9BFF, 0x1560E8)))
            if !flat { HStack { Circle().fill(.white).frame(width: 34); Spacer(); Circle().fill(.white).frame(width: 34) }.padding(.horizontal, 62) }
        }
        .frame(width: 430, height: 158).shadow(color: .black.opacity(flat ? 0 : 0.18), radius: 18, y: 10)
        .rotationEffect(.degrees(-28)).position(x: pivot.x - 120, y: pivot.y + 64)
    }
    static func tone(_ top: UInt32, _ bottom: UInt32) -> LinearGradient { LinearGradient(colors: [Theme.pair(top, top), Theme.pair(bottom, bottom)], startPoint: .top, endPoint: .bottom) }
}

/// On macOS's own icon grid: a rounded square of 824 in 1024.
struct AppIcon: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 186, style: .continuous)
        shape.fill(Knife.tone(0xFFFFFF, 0xE9ECF1))
            .overlay { Knife().scaleEffect(1.12).offset(x: 4, y: 4) }.clipShape(shape)
            .overlay { shape.strokeBorder(.black.opacity(0.05), lineWidth: 2) }
            .frame(width: 824, height: 824).shadow(color: .black.opacity(0.28), radius: 14, y: 10).frame(width: 1024, height: 1024)
    }

    @MainActor static func write(to url: URL) {
        guard let image = ImageRenderer(content: AppIcon()).cgImage else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
    }

    @MainActor static let menu: NSImage = {
        let renderer = ImageRenderer(content: Knife(flat: true).offset(x: -40, y: 26).scaleEffect(18.5 / 640).frame(width: 18, height: 18)); renderer.scale = 4
        let image = renderer.cgImage.map { NSImage(cgImage: $0, size: .init(width: 18, height: 18)) } ?? NSImage()
        image.isTemplate = true
        return image
    }()
}
