import AppKit
import Registry
import SwiftUI

/// A blade pointing up from its pivot at the bottom: a straight spine all the way to the point, and an edge that curves up to meet it.
struct Blade: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path(); let w = r.width, h = r.height, turn = w * 1.35
        p.move(to: .init(x: 0, y: h)); p.addLine(to: .init(x: 0, y: w * 0.09)); p.addQuadCurve(to: .init(x: w * 0.11, y: w * 0.05), control: .init(x: 0, y: -w * 0.03))
        p.addCurve(to: .init(x: w, y: turn), control1: .init(x: w * 0.62, y: turn * 0.36), control2: .init(x: w, y: turn * 0.62)); p.addLine(to: .init(x: w, y: h)); p.closeSubpath()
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
            blade(0xFFA550, 0xF07A14, 70, 280, 84); blade(0x2CC4B1, 0x0F9585, 22, 335, 88); blade(0x7B7BFA, 0x5252DC, -26, 375, 92)
            handle
        }.compositingGroup().frame(width: 640, height: 640)
    }
    private func blade(_ top: UInt32, _ bottom: UInt32, _ turn: Double, _ length: Double, _ width: Double) -> some View {
        ZStack {
            if flat { Blade().stroke(.black, lineWidth: 60).blendMode(.destinationOut) }
            Blade().fill(flat ? AnyShapeStyle(.black) : AnyShapeStyle(Self.tone(top, bottom)))
            if !flat {
                // The ground edge catches the light, and the notch is where a nail goes.
                Blade().fill(.white.opacity(0.22)).mask(alignment: .trailing) { Rectangle().frame(width: width * 0.26) }
                Capsule().fill(.black.opacity(0.24)).frame(width: 13, height: 74).position(x: width * 0.24, y: length * 0.4)
            }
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
            .overlay { Knife().scaleEffect(1.12).offset(x: -40, y: 4) }.clipShape(shape)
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
