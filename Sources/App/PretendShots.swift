#if DEBUG
import AppKit
import SwiftUI

/// Made-up screenshots, so pictures of Screenshot Sweep never show anyone's own.
struct PretendShot: View {
    static let kinds = ["Other", "Error message", "Code", "Receipt", "Chat"]
    let n: Int
    private var turn: Int { n / 5 }

    var body: some View {
        ZStack {
            LinearGradient(colors: [[Color(red: 0.55, green: 0.72, blue: 0.86), Color(red: 0.33, green: 0.47, blue: 0.68)], [Color(red: 0.95, green: 0.77, blue: 0.6), Color(red: 0.8, green: 0.45, blue: 0.42)], [Color(red: 0.62, green: 0.78, blue: 0.68), Color(red: 0.25, green: 0.45, blue: 0.45)], [Color(red: 0.78, green: 0.7, blue: 0.88), Color(red: 0.42, green: 0.36, blue: 0.62)]][turn % 4], startPoint: .top, endPoint: .bottom)
            content
        }.frame(width: 720, height: 450).environment(\.colorScheme, .light)
    }
    @ViewBuilder private var content: some View {
        switch n % 5 {
        case 0: window(.white, 560, 350) { map }
        case 1: VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 54)).foregroundStyle(.yellow)
            Text(["The disk “Backup” wasn’t ejected", "The printer isn’t responding", "Notes quit unexpectedly", "You’re not connected"][turn % 4]).font(.system(size: 24, weight: .bold)).multilineTextAlignment(.center)
            Text(["Eject it before you unplug it.", "Check that it’s on, then try again.", "Open it again to carry on.", "Check your Wi-Fi, then try again."][turn % 4]).font(.system(size: 17)).foregroundStyle(.secondary)
            Text("OK").font(.system(size: 18, weight: .medium)).foregroundStyle(.white).frame(width: 260, height: 38).background(.blue, in: .rect(cornerRadius: 9))
        }.padding(30).frame(width: 370).background(.white, in: .rect(cornerRadius: 22)).shadow(color: .black.opacity(0.3), radius: 24, y: 12)
        case 2: window(Color(red: 0.12, green: 0.13, blue: 0.17), 600, 370) {
            VStack(alignment: .leading, spacing: 13) {
                ForEach(0..<9) { i in HStack(spacing: 9) {
                    Text("\(i + 1 + turn * 12)").font(.system(size: 14, design: .monospaced)).foregroundStyle(.white.opacity(0.3)).frame(width: 28, alignment: .trailing)
                    ForEach(0..<(2 + (i * 7 + turn) % 3), id: \.self) { j in Capsule().fill([Color.pink, .cyan, .white.opacity(0.7), .orange, .green][(i + j * 2 + turn) % 5].opacity(0.85)).frame(width: 42 + Double((i * 37 + j * 53 + turn * 19) % 95), height: 9) }
                }.padding(.leading, Double([0, 1, 1, 2, 2, 1, 1, 0, 0][i]) * 22) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(18)
        }
        case 3: VStack(spacing: 9) {
            Text(["Corner Bakery", "Fern & Co Plants", "Harbour Books", "Northside Bikes"][turn % 4]).font(.system(size: 24, weight: .bold, design: .serif))
            Text("Order \(1042 + turn * 317)").font(.system(size: 14, design: .monospaced)).foregroundStyle(.secondary)
            line
            ForEach([[("Rye loaf", "6.50"), ("Two coffees", "7.00")], [("Fern, small", "14.00"), ("Clay pot", "9.50")], [("Atlas of Birds", "32.00"), ("Bookmark", "3.00")], [("Inner tube", "8.00"), ("Fitting", "12.00")]][turn % 4], id: \.0) { item in HStack { Text(item.0); Spacer(); Text(item.1) } }
            line
            HStack { Text("Total"); Spacer(); Text(["$13.50", "$23.50", "$35.00", "$20.00"][turn % 4]) }.fontWeight(.bold)
            HStack(spacing: 3) { ForEach(0..<34) { i in Rectangle().fill(.black).frame(width: Double([1, 3, 2, 1, 4][(i * 3 + turn) % 5]), height: 42) } }.padding(.top, 8)
        }.font(.system(size: 17, design: .monospaced)).padding(26).frame(width: 330).background(.white).shadow(color: .black.opacity(0.25), radius: 18, y: 10)
        default: window(.white, 480, 380) {
            VStack(spacing: 10) {
                ForEach(Array([["Are we still on for Saturday?", "Yes! Ten o’clock?", "Perfect. I’ll bring lunch"], ["Did the parcel come?", "Just now, thank you", "Hope it fits!"], ["Which platform?", "Four, by the clock", "See you in five"], ["How was the show?", "Loved it", "Tell me everything"]][turn % 4].enumerated()), id: \.offset) { i, words in
                    Text(words).font(.system(size: 18)).foregroundStyle(i == 1 ? .white : .black).padding(.horizontal, 16).padding(.vertical, 10).background(i == 1 ? Color.blue : Color(white: 0.91), in: .rect(cornerRadius: 20)).frame(maxWidth: .infinity, alignment: i == 1 ? .trailing : .leading)
                }
                Spacer(minLength: 0)
            }.padding(20)
        }
        }
    }
    private var line: some View { Rectangle().fill(.black.opacity(0.2)).frame(height: 1).padding(.vertical, 3) }
    private var map: some View {
        Canvas { c, size in
            c.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: 0.92, green: 0.93, blue: 0.88)))
            c.fill(Path(ellipseIn: CGRect(x: size.width * (0.5 + Double(turn % 2) * 0.15), y: -40, width: 320, height: 210)), with: .color(Color(red: 0.62, green: 0.8, blue: 0.92)))
            c.fill(Path(roundedRect: CGRect(x: 40 + Double(turn) * 30, y: 170, width: 150, height: 100), cornerRadius: 14), with: .color(Color(red: 0.7, green: 0.85, blue: 0.62)))
            for i in 0..<7 { var p = Path(); p.move(to: .init(x: Double(i) * 100 - 60, y: 0)); p.addLine(to: .init(x: Double(i) * 100 + Double(turn) * 26, y: size.height)); p.move(to: .init(x: 0, y: Double(i) * 62)); p.addLine(to: .init(x: size.width, y: Double(i) * 62 + 24)); c.stroke(p, with: .color(.white), lineWidth: 7) }
            var way = Path(); way.move(to: .init(x: 90, y: size.height - 40)); way.addCurve(to: .init(x: size.width - 130, y: 110), control1: .init(x: 220, y: 90), control2: .init(x: 330, y: 290)); c.stroke(way, with: .color(.blue), style: .init(lineWidth: 8, lineCap: .round))
        }.overlay(alignment: .topTrailing) { Image(systemName: "mappin.circle.fill").font(.system(size: 42)).foregroundStyle(.white, .red).padding(.top, 66).padding(.trailing, 108) }
    }
    private func window(_ color: Color, _ w: Double, _ h: Double, @ViewBuilder _ inside: () -> some View) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) { ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0).frame(width: 13, height: 13) }; Spacer() }.padding(12).background(.black.opacity(0.06))
            inside()
        }.frame(width: w, height: h).background(color).clipShape(.rect(cornerRadius: 14)).shadow(color: .black.opacity(0.3), radius: 22, y: 12)
    }

    @MainActor static func all(in folder: URL) -> [URL] {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (0..<16).compactMap { n in
            let url = folder.appendingPathComponent(String(format: "Screenshot 2026-%02d-%02d at %02d.%02d.10.png", 12 - n / 2, 3 + n * 5 % 25, 9 + n % 10, 7 + n * 3))
            let maker = ImageRenderer(content: PretendShot(n: n)); maker.scale = 1.5
            guard let image = maker.cgImage, let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]), (try? data.write(to: url)) != nil else { return nil }
            return url
        }
    }
}
#endif
