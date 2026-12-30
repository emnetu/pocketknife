import Registry
import SwiftUI

/// More of the small pictures, made from the same parts as the ones in Kit.
extension ToolScene {
    private func sheet(_ w: Double, _ h: Double, radius: Double = 8, @ViewBuilder _ inside: () -> some View) -> some View {
        inside().foregroundStyle(.black.opacity(0.82)).frame(width: w, height: h).background(.white, in: .rect(cornerRadius: radius, style: .continuous)).clipShape(.rect(cornerRadius: radius, style: .continuous)).shadow(color: .black.opacity(0.18), radius: 5, y: 3)
    }
    private func says(_ text: String, _ size: Double = 13, _ weight: Font.Weight = .bold, code: Bool = false) -> some View { Text(text).font(.system(size: size, weight: weight, design: code ? .monospaced : .rounded)).lineLimit(1).fixedSize() }
    private func wave(_ count: Int = 17, _ height: Double = 56, _ color: Color? = nil, rough: Bool = false) -> some View {
        HStack(spacing: 3.5) {
            ForEach(0..<count, id: \.self) { i in
                let part = abs(sin(Double(i) * 0.9) * 0.62 + sin(Double(i) * 0.37 + 1) * 0.38), low = rough ? 0.3 : 0.12
                Capsule().fill(color ?? tint).frame(width: 4, height: max(5, height * (low + (1 - low) * (on ? abs(sin(Double(i) * 0.7 + 2)) : part))))
            }
        }
    }
    private func line(_ w: Double, _ color: Color = .black.opacity(0.16), _ h: Double = 4) -> some View { Capsule().fill(color).frame(width: w, height: h) }
    private func lines(_ widths: [Double], _ gap: Double = 6) -> some View { VStack(alignment: .leading, spacing: gap) { ForEach(widths.indices, id: \.self) { line(widths[$0]) } } }
    private func laptop(@ViewBuilder _ inside: () -> some View) -> some View {
        VStack(spacing: 0) {
            ZStack { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(red: 0.13, green: 0.14, blue: 0.17)); inside().frame(width: 118, height: 72).background(LinearGradient(colors: [tint.opacity(0.55), tint], startPoint: .top, endPoint: .bottom)).clipShape(.rect(cornerRadius: 4, style: .continuous)) }.frame(width: 126, height: 80)
            UnevenRoundedRectangle(bottomLeadingRadius: 6, bottomTrailingRadius: 6).fill(Color(red: 0.78, green: 0.8, blue: 0.83)).frame(width: 152, height: 8)
        }.shadow(color: .black.opacity(0.2), radius: 6, y: 4)
    }
    private func key(_ label: String, _ size: Double = 38) -> some View { Text(label).font(.system(size: size * 0.42, weight: .semibold, design: .rounded)).foregroundStyle(.black.opacity(0.75)).frame(width: size, height: size).background(.white, in: .rect(cornerRadius: size * 0.2, style: .continuous)).shadow(color: .black.opacity(0.28), radius: 0, y: 2.5).shadow(color: .black.opacity(0.12), radius: 4, y: 3) }
    private func toggle(_ on: Bool) -> some View { Capsule().fill(on ? tint : .black.opacity(0.15)).frame(width: 27, height: 16).overlay(alignment: on ? .trailing : .leading) { Circle().fill(.white).padding(2) } }
    private func appTile(_ size: Double, _ name: String = "app.fill") -> some View { RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).fill(LinearGradient(colors: [Color(red: 1, green: 0.72, blue: 0.4), Color(red: 0.95, green: 0.42, blue: 0.36)], startPoint: .top, endPoint: .bottom)).frame(width: size, height: size).overlay { Image(systemName: name).font(.system(size: size * 0.42, weight: .bold)).foregroundStyle(.white) }.shadow(color: .black.opacity(0.2), radius: 4, y: 3) }
    private func dial(_ part: Double, _ symbol: String) -> some View {
        ZStack {
            Circle().trim(from: 0.12, to: 0.88).stroke(.white.opacity(0.75), style: .init(lineWidth: 12, lineCap: .round)).rotationEffect(.degrees(90))
            Circle().trim(from: 0.12, to: 0.12 + 0.76 * part).stroke(tint, style: .init(lineWidth: 12, lineCap: .round)).rotationEffect(.degrees(90))
            Image(systemName: symbol).font(.system(size: 26, weight: .bold)).foregroundStyle(tint)
        }.frame(width: 90, height: 90)
    }

    @ViewBuilder var filmAndSound: some View {
        switch tool.id {
        case "trim-video", "trim-audio":
            ZStack {
                if tool.id == "trim-video" { film(148, 70) } else { sheet(150, 70) { wave(18, 48) } }
                HStack { Rectangle().fill(.black.opacity(0.5)).frame(width: on ? 40 : 22); Spacer(); Rectangle().fill(.black.opacity(0.5)).frame(width: on ? 40 : 30) }.frame(width: 148, height: 70).clipShape(.rect(cornerRadius: 7))
                RoundedRectangle(cornerRadius: 6).strokeBorder(Color(red: 1, green: 0.8, blue: 0.2), lineWidth: 5).frame(width: on ? 68 : 96, height: 80).offset(x: on ? 0 : -4)
            }
        case "extract-audio": ZStack { film(98, 66).offset(x: -34); sheet(82, 54) { wave(9, 34) }.offset(x: on ? 54 : 46, y: 16) }
        case "convert-audio": ZStack { sheet(140, 74) { wave(17, 50) }; chip("WAV", false).offset(x: -46, y: 38); chip("MP3").offset(x: 46, y: -36) }
        case "clean-audio": ZStack { sheet(154, 78) { HStack(spacing: 8) { wave(9, 58, .black.opacity(0.22), rough: true); wave(9, 58) } }; Capsule().fill(tint).frame(width: 4, height: 96).offset(x: on ? -40 : 0); glyph("sparkles", 13).offset(x: on ? -40 : 0, y: -46) }
        case "mute-video": ZStack { film(124, 80); glyph("speaker.slash.fill", 19).scaleEffect(on ? 1.12 : 1).offset(x: 48, y: 32) }
        case "change-speed": ZStack { ForEach(0..<3, id: \.self) { i in film(96, 66).opacity([0.3, 0.55, 1][i]).offset(x: Double(i) * (on ? 26 : 16) - (on ? 26 : 16)) }; chip("0.5×", false).offset(x: -52, y: 42); chip("2×").offset(x: 56, y: -40) }
        case "resize-video": ZStack { film(120, 74).opacity(0.45); photo(50, 92, .pear).offset(x: on ? 0 : 8); Image(systemName: "arrow.left.and.right").font(.system(size: 17, weight: .heavy)).foregroundStyle(tint).offset(x: -62, y: 48) }
        case "merge-videos": ZStack { film(82, 60).offset(x: on ? -40 : -48); film(82, 60).offset(x: on ? 40 : 48); glyph("plus", 14) }
        case "replace-audio": ZStack { film(120, 70).offset(y: -14); sheet(120, 32) { wave(15, 20, Theme.color(.audio)) }.offset(y: on ? 34 : 40) }
        case "extract-frames": ZStack { film(136, 60).offset(y: 18); photo(62, 46).rotationEffect(.degrees(-7)).offset(x: -30, y: on ? -34 : -20); photo(62, 46).rotationEffect(.degrees(6)).offset(x: 32, y: on ? -38 : -24) }
        case "burn-subtitles": ZStack { photo(144, 94); says("Two pears, one table", 11).foregroundStyle(.white).padding(.horizontal, 8).frame(height: 20).background(.black.opacity(0.72), in: .rect(cornerRadius: 4)).offset(y: on ? 28 : 32) }
        case "download-video": ZStack { film(118, 74).offset(y: -12); glyph("arrow.down", 19).offset(y: on ? 42 : 32) }
        case "record-audio": ZStack { sheet(152, 60) { wave(18, 42) }; glyph("mic.fill", 20).offset(y: on ? -36 : -32) }
        case "media-info": ZStack { photo(96, 72).offset(x: -34, y: -4); sheet(84, 76) { VStack(alignment: .leading, spacing: 7) { ForEach(["H.264", "24 fps", "48 kHz"], id: \.self) { t in HStack(spacing: 5) { Circle().fill(tint).frame(width: 5); says(t, 10.5, .semibold) } } } }.offset(x: on ? 50 : 44, y: 14) }
        case "transcribe": ZStack { wave(9, 60).offset(x: -56); Image(systemName: "arrow.right").font(.system(size: 15, weight: .heavy)).foregroundStyle(tint).offset(x: -14); page(66, 88, lines: 6).offset(x: 42) }
        case "text-to-speech": ZStack { page(66, 88, lines: 6).offset(x: -44); wave(10, 62, Theme.color(.audio)).offset(x: 40) }
        default: pages
        }
    }

    @ViewBuilder private var pages: some View {
        switch tool.id {
        case "mark-up": ZStack { photo(136, 96); Ellipse().trim(from: 0, to: on ? 1 : 0.93).stroke(.red, style: .init(lineWidth: 4, lineCap: .round)).frame(width: 60, height: 66).offset(x: -11, y: 6); Image(systemName: "arrow.down.left").font(.system(size: 27, weight: .heavy)).foregroundStyle(.red).offset(x: 40, y: -26) }
        case "redact": ZStack { sheet(98, 104) { VStack(alignment: .leading, spacing: 8) { line(40, tint, 6); line(70); RoundedRectangle(cornerRadius: 2).fill(.black).frame(width: on ? 74 : 56, height: 12); line(62); RoundedRectangle(cornerRadius: 2).fill(.black).frame(width: on ? 58 : 38, height: 12); line(70) } } }
        case "organize-pdf": HStack(spacing: 9) { page(44, 60, lines: 3); page(44, 60, .red.opacity(0.7), lines: 3).offset(y: on ? -20 : -13).rotationEffect(.degrees(-5)); page(44, 60, .black.opacity(0.6), lines: 3) }
        case "fill-sign": ZStack { page(84, 106, lines: 4); Image(systemName: "signature").font(.system(size: 34, weight: .medium)).foregroundStyle(Color(red: 0.1, green: 0.25, blue: 0.7)).offset(x: 4, y: 28).scaleEffect(on ? 1.08 : 1); line(60, .black.opacity(0.4), 1.5).offset(y: 44) }
        case "searchable-pdf": ZStack { page(84, 104, lines: 6); RoundedRectangle(cornerRadius: 3).fill(Color.yellow.opacity(0.6)).blendMode(.multiply).frame(width: on ? 60 : 38, height: 11).offset(x: on ? -2 : -12, y: 0); glyph("magnifyingglass", 17).offset(x: 42, y: 32) }
        case "pdf-to-word": ZStack { page(62, 82).offset(x: -42, y: 4); page(62, 82, Color(red: 0.16, green: 0.38, blue: 0.75)).offset(x: 42, y: -4); glyph("arrow.right", 13); chip("W").offset(x: 66, y: 34) }
        case "word-to-pdf": ZStack { page(62, 82, Color(red: 0.16, green: 0.38, blue: 0.75)).offset(x: -42, y: 4); page(62, 82).offset(x: 42, y: -4); glyph("arrow.right", 13); chip("PDF").offset(x: 60, y: 36) }
        case "office-to-pdf": ZStack { sheet(76, 48) { HStack(alignment: .bottom, spacing: 5) { ForEach([18.0, 28, 22, 34], id: \.self) { h in RoundedRectangle(cornerRadius: 1.5).fill(tint).frame(width: 9, height: h) } } }.offset(x: -42, y: -24); sheet(76, 48) { Grid(horizontalSpacing: 3, verticalSpacing: 3) { ForEach(0..<4, id: \.self) { r in GridRow { ForEach(0..<4, id: \.self) { _ in Rectangle().fill(r == 0 ? Color.green.opacity(0.7) : .black.opacity(0.12)).frame(width: 14, height: 7) } } } } }.offset(x: -42, y: 28); page(60, 82).offset(x: on ? 48 : 44); chip("PDF").offset(x: 62, y: 40) }
        case "crop-pdf": ZStack { page(94, 110).opacity(0.5); page(66, 78).clipped(); corners(on ? 74 : 88, on ? 86 : 100) }
        case "lock-pdf", "unlock-pdf": ZStack { page(78, 100); glyph(tool.id == "lock-pdf" ? (on ? "lock.fill" : "lock.open.fill") : (on ? "lock.open.fill" : "lock.fill"), 24).offset(x: 26, y: 24) }
        case "convert-documents": ZStack { page(56, 74, lines: 4).rotationEffect(.degrees(-8)).offset(x: -46); page(56, 74, lines: 4).rotationEffect(.degrees(8)).offset(x: 46); page(60, 80, lines: 4); chip("RTF", false).offset(x: -58, y: 40); chip("MD").offset(x: 58, y: 40) }
        case "web-to-pdf": ZStack { window(112, 78).offset(x: -20, y: -8); page(56, 74).offset(x: on ? 56 : 50, y: 16); chip("PDF").offset(x: 60, y: 50) }
        case "ask-document": ZStack { page(76, 100).offset(x: -34); bubble("Which day?", true).offset(x: 34, y: -28); bubble("The first.", false).offset(x: 40, y: on ? 8 : 12) }
        case "summarize": ZStack { page(70, 104, lines: 6).offset(x: -40); sheet(72, 40) { lines([48, 34]) }.offset(x: on ? 46 : 42); Image(systemName: "arrowtriangle.right.fill").foregroundStyle(tint).offset(x: 1) }
        case "translate": ZStack { sheet(76, 62) { says("Hello", 19) }.rotationEffect(.degrees(-5)).offset(x: -34, y: -12); sheet(76, 62) { says("Hola", 19).foregroundStyle(tint) }.rotationEffect(.degrees(on ? 0 : 5)).offset(x: 34, y: 14) }
        case "extract-pages": page()
        default: filesAndWords
        }
    }
    private func bubble(_ text: String, _ mine: Bool) -> some View { says(text, 12, .semibold).foregroundStyle(mine ? .white : .black.opacity(0.8)).padding(.horizontal, 10).frame(height: 28).background(mine ? tint : .white, in: .rect(cornerRadius: 12, style: .continuous)).shadow(color: .black.opacity(0.15), radius: 3, y: 2) }

    @ViewBuilder private var filesAndWords: some View {
        switch tool.id {
        case "storage-explorer":
            HStack(spacing: 4) { block(.purple.opacity(0.75), 62, 100); VStack(spacing: 4) { block(tint, 58, 56); HStack(spacing: 4) { block(.orange, 27, 40); block(.pink, 27, 40) } }; VStack(spacing: 4) { block(.teal, 30, 34); block(.gray, 30, 62) } }.scaleEffect(on ? 1.05 : 1)
        case "find-duplicates": ZStack { photo(86, 64).opacity(0.6).offset(x: on ? 34 : 22, y: on ? 18 : 12); photo(86, 64).offset(x: -18, y: -10); glyph("equal", 15).offset(x: 46, y: -36) }
        case "free-up-space": ZStack { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white).frame(width: 150, height: 52).shadow(color: .black.opacity(0.16), radius: 5, y: 3); HStack(spacing: 3) { RoundedRectangle(cornerRadius: 7).fill(tint).frame(width: on ? 42 : 82, height: 30); RoundedRectangle(cornerRadius: 7).fill(tint.opacity(0.2)).frame(width: on ? 88 : 48, height: 30) } }
        case "screenshot-sweep": ZStack { window(82, 58).rotationEffect(.degrees(-12)).offset(x: on ? -50 : -34, y: 8); window(82, 58).rotationEffect(.degrees(8)).offset(x: on ? 40 : 24, y: 12); window(82, 58).rotationEffect(.degrees(-2)).offset(y: -14); glyph("trash.fill", 15).offset(x: 58, y: 38) }
        case "unzip": ZStack { photo(58, 44).rotationEffect(.degrees(9)).offset(x: 34, y: on ? -36 : -22); page(46, 60, Color(red: 0.85, green: 0.3, blue: 0.3)).rotationEffect(.degrees(-9)).offset(x: -32, y: on ? -30 : -16); RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint).frame(width: 118, height: 56).offset(y: 30).shadow(color: .black.opacity(0.2), radius: 5, y: 3); VStack(spacing: 2) { ForEach(0..<6, id: \.self) { i in RoundedRectangle(cornerRadius: 1).fill(.white).frame(width: 8, height: 4).offset(x: i % 2 == 0 ? -4 : 4) } }.offset(y: 34) }
        case "batch-rename": VStack(spacing: 7) { ForEach(1..<4, id: \.self) { i in HStack(spacing: 7) { Still().frame(width: 30, height: 22).clipShape(.rect(cornerRadius: 3)); says(on ? "Trip \(i)" : ["IMG_2041", "IMG_2042", "DSC0077"][i - 1], 12, .semibold).frame(width: 74, alignment: .leading) }.foregroundStyle(.black.opacity(0.8)).padding(.horizontal, 8).frame(height: 30).background(.white, in: .rect(cornerRadius: 7, style: .continuous)).shadow(color: .black.opacity(0.12), radius: 3, y: 2) } }
        case "organize-downloads": ZStack { ForEach(0..<3, id: \.self) { i in Image(systemName: "folder.fill").font(.system(size: 42)).foregroundStyle([Theme.color(.images), tint, Theme.color(.docs)][i]).shadow(color: .black.opacity(0.15), radius: 3, y: 2).offset(x: Double(i - 1) * 56, y: 26) }; photo(36, 27).offset(x: -54, y: on ? 6 : -28); film(40, 30).offset(y: on ? 4 : -36); page(26, 34, lines: 2).offset(x: 56, y: on ? 4 : -28) }
        case "ask": ZStack { bubble("Find my lease", true).offset(x: 24, y: -26); sheet(118, 42, radius: 12) { HStack(spacing: 9) { page(22, 29, lines: 2); lines([54, 36]) } }.offset(x: -12, y: on ? 18 : 22) }
        case "qr-code", "wifi-qr": ZStack { Mosaic2().frame(width: 72, height: 72).padding(8).background(.white, in: .rect(cornerRadius: 10, style: .continuous)).shadow(color: .black.opacity(0.18), radius: 5, y: 3); if tool.id == "wifi-qr" { glyph("wifi", 17) }; corners(on ? 118 : 126, on ? 98 : 104) }
        case "screenshot": ZStack { window(132, 88).opacity(0.6); Rectangle().fill(tint.opacity(0.18)).frame(width: on ? 104 : 80, height: on ? 72 : 56); corners(on ? 104 : 80, on ? 72 : 56); glyph("camera.fill", 13).offset(x: 62, y: 42) }
        case "capture-text": ZStack { photo(140, 94); says("Fresh pears", 16).foregroundStyle(.white).padding(5).background(tint.opacity(0.75), in: .rect(cornerRadius: 4)).offset(y: 20); corners(118, 36).offset(y: 20) }
        case "color-picker": ZStack { photo(140, 96); Circle().fill(Color(red: 0.75, green: 0.8, blue: 0.26)).frame(width: 46, height: 46).overlay(Circle().strokeBorder(.white, lineWidth: 5)).shadow(color: .black.opacity(0.35), radius: 5, y: 3).offset(x: on ? 20 : -14, y: on ? 6 : 0); chip("#BFCC42", false).offset(x: 34, y: 40) }
        case "coordinate-picker": ZStack { window(140, 94).opacity(0.7); Rectangle().fill(tint).frame(width: 150, height: 1.5).offset(y: on ? 6 : 14); Rectangle().fill(tint).frame(width: 1.5, height: 104).offset(x: on ? 6 : 16); chip("640, 418").offset(x: on ? 46 : 54, y: on ? 26 : 34) }
        case "word-counter": ZStack { page(74, 98, lines: 6).offset(x: -40); VStack(spacing: -2) { says(on ? "1,250" : "1,248", 30, .heavy).foregroundStyle(tint); says("words", 12).foregroundStyle(tint) }.offset(x: 46) }
        case "case-converter": HStack(spacing: 10) { key("a", 52); Image(systemName: "arrow.right").font(.system(size: 17, weight: .heavy)).foregroundStyle(tint); key("A", 52).offset(y: on ? -4 : 0) }
        case "clean-links": ZStack { sheet(168, 32, radius: 16) { HStack(spacing: 0) { says("shop.com/pears", 11, .semibold); says("?utm_src=ad", 11, .semibold).foregroundStyle(.red).strikethrough().opacity(on ? 0 : 1) } }; glyph("scissors", 14).offset(x: 24, y: 28) }
        case "lorem-ipsum": sheet(110, 100) { VStack(alignment: .leading, spacing: 7) { says("Lorem ipsum", 13); lines([82, 74, 82, 60, 78, 44]) } }
        case "unicode-inspector": HStack(spacing: 8) { ForEach(["é", "ß", "→"], id: \.self) { c in VStack(spacing: 3) { key(c, 46); says(["é": "00E9", "ß": "00DF", "→": "2192"][c] ?? "", 10, .bold, code: true).foregroundStyle(tint) } } }
        default: code
        }
    }
    private func block(_ color: Color, _ w: Double, _ h: Double) -> some View { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(color.gradient).frame(width: w, height: h) }

    @ViewBuilder private var code: some View {
        switch tool.id {
        case "developer": HStack(spacing: 8) { ForEach(["{ }", "#", ".*"], id: \.self) { c in sheet(50, 62, radius: 10) { says(c, 20, .heavy, code: true).foregroundStyle(c == "#" ? .orange : c == ".*" ? .pink : tint) }.offset(y: on ? (c == "#" ? -5 : 3) : 0) } }
        case "json-formatter": ZStack { sheet(118, 98) { VStack(alignment: .leading, spacing: 6) { says("{", 14, .bold, code: true).foregroundStyle(tint); HStack(spacing: 5) { line(26, tint, 5); line(38, .orange, 5) }.padding(.leading, on ? 16 : 10); HStack(spacing: 5) { line(34, tint, 5); line(22, .pink, 5) }.padding(.leading, on ? 16 : 10); says("}", 14, .bold, code: true).foregroundStyle(tint) }.frame(width: 90, alignment: .leading) } }
        case "csv-json": ZStack { sheet(74, 60) { Grid(horizontalSpacing: 4, verticalSpacing: 4) { ForEach(0..<4, id: \.self) { r in GridRow { ForEach(0..<3, id: \.self) { _ in Rectangle().fill(r == 0 ? tint : .black.opacity(0.14)).frame(width: 16, height: 7) } } } } }.offset(x: -44, y: -10); sheet(74, 60) { says("{ }", 24, .heavy, code: true).foregroundStyle(tint) }.offset(x: 44, y: 10); glyph("arrow.left.arrow.right", 12) }
        case "base64": VStack(spacing: 9) { sheet(120, 32) { says("pears", 14, .bold, code: true) }; Image(systemName: "arrow.up.arrow.down").font(.system(size: 15, weight: .heavy)).foregroundStyle(tint); sheet(120, 32) { says("cGVhcnM=", 14, .bold, code: true).foregroundStyle(tint) } }
        case "hash-generator": ZStack { page(56, 74).offset(x: -56); Image(systemName: "arrow.right").font(.system(size: 14, weight: .heavy)).foregroundStyle(tint).offset(x: -13); Image(systemName: "touchid").font(.system(size: 66, weight: .regular)).foregroundStyle(tint).offset(x: 42).scaleEffect(on ? 1.05 : 1) }
        case "uuid-generator": VStack(spacing: 7) { ForEach(["7F3A-91C2", "B04E-5D18", "2C96-E7A0"], id: \.self) { id in sheet(118, 27, radius: 7) { says(id, 13, .bold, code: true).foregroundStyle(id.hasPrefix("7") ? tint : .black.opacity(0.7)) } } }
        case "password-generator": ZStack { sheet(154, 42, radius: 12) { says(on ? "k7#Qm!x2Rv" : "••••••••••", 17, .bold, code: true) }; glyph("key.fill", 17).offset(x: 62, y: 28) }
        case "timestamp-converter": VStack(spacing: 9) { sheet(126, 32) { says("1798570800", 14, .bold, code: true) }; Image(systemName: "arrow.down").font(.system(size: 14, weight: .heavy)).foregroundStyle(tint); sheet(126, 32) { says("29 Dec, 19:00", 13).foregroundStyle(tint) } }
        case "jwt-decoder": HStack(spacing: 4) { ForEach([Color.red, .purple, .blue], id: \.self) { c in VStack(spacing: 5) { RoundedRectangle(cornerRadius: 5).fill(c.opacity(0.8)).frame(width: 46, height: 18); sheet(46, 54, radius: 6) { lines([30, 22, 30]) }.offset(y: on ? 3 : 0) } } }
        case "diff-checker": HStack(spacing: 8) { ForEach(0..<2, id: \.self) { side in sheet(74, 92) { VStack(alignment: .leading, spacing: 8) { line(54); RoundedRectangle(cornerRadius: 3).fill((side == 0 ? Color.red : .green).opacity(on ? 0.6 : 0.38)).frame(width: 58, height: 14); line(46); line(54); RoundedRectangle(cornerRadius: 3).fill((side == 0 ? Color.red : .green).opacity(on ? 0.6 : 0.38)).frame(width: side == 0 ? 34 : 50, height: 14) } } } }
        case "regex-tester": VStack(spacing: 10) { sheet(136, 32) { says("/[a-z]+@/", 14, .bold, code: true).foregroundStyle(tint) }; sheet(136, 46) { HStack(spacing: 2) { says("ask ", 13, .medium, code: true); says("ana@", 13, .bold, code: true).padding(.vertical, 2).background(tint.opacity(on ? 0.5 : 0.28), in: .rect(cornerRadius: 3)); says("x.com", 13, .medium, code: true) } } }
        default: mac
        }
    }

    @ViewBuilder private var mac: some View {
        switch tool.id {
        case "keep-awake": laptop { Image(systemName: on ? "sun.max.fill" : "cup.and.saucer.fill").font(.system(size: 34)).foregroundStyle(.white) }
        case "presentation-mode": laptop { sheet(70, 44, radius: 3) { HStack(alignment: .bottom, spacing: 4) { ForEach([14.0, 22, 30], id: \.self) { h in Rectangle().fill(.orange).frame(width: 9, height: h) } } }.scaleEffect(on ? 1.25 : 1) }
        case "clipboard-history": ZStack { ForEach(0..<3, id: \.self) { i in sheet(96, 58) { if i == 2 { lines([62, 70, 40]) } else { Color.white } }.scaleEffect(0.84 + Double(i) * 0.08).offset(y: Double(2 - i) * (on ? -22 : -15) + 14) }; glyph("doc.on.clipboard", 13).offset(x: 48, y: 40) }
        case "eject-disks": VStack(spacing: 8) { Image(systemName: "eject.fill").font(.system(size: 36)).foregroundStyle(tint).offset(y: on ? -5 : 0); RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white).frame(width: 112, height: 34).overlay(alignment: .trailing) { Circle().fill(.green).frame(width: 7).padding(12) }.shadow(color: .black.opacity(0.18), radius: 5, y: 3) }
        case "battery-health": HStack(spacing: 3) { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white, lineWidth: 6).frame(width: 128, height: 64).background(alignment: .leading) { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.green.gradient).frame(width: on ? 108 : 94, height: 44).padding(.leading, 10) }.overlay { says("88%", 21, .heavy).foregroundStyle(.white).shadow(color: .black.opacity(0.3), radius: 1) }; Capsule().fill(.white).frame(width: 7, height: 24) }.shadow(color: .black.opacity(0.14), radius: 4, y: 2)
        case "network-speed": dial(on ? 0.86 : 0.62, "wifi")
        case "disk-speed": dial(on ? 0.94 : 0.74, "internaldrive.fill")
        case "uninstall-app": ZStack { appTile(66).offset(x: -16, y: -6); ForEach(0..<3, id: \.self) { i in page(24, 31, lines: 2).rotationEffect(.degrees(Double(i) * 9 - 9)).offset(x: 34 + Double(i) * (on ? 20 : 15), y: 16 - Double(i) * 9) }; glyph("trash.fill", 14).offset(x: -46, y: 34) }
        case "startup-items": sheet(146, 98) { VStack(spacing: 9) { ForEach(0..<3, id: \.self) { i in HStack(spacing: 8) { RoundedRectangle(cornerRadius: 5).fill([Color.orange, .blue, .pink][i].gradient).frame(width: 19, height: 19); line([48, 36, 44][i]); Spacer(); toggle(i == 0 || (i == 1 && !on)) }.frame(width: 120) } } }
        case "hidden-settings": sheet(146, 98) { VStack(spacing: 11) { ForEach(0..<3, id: \.self) { i in HStack { line([66, 50, 72][i], .black.opacity(0.22), 5); Spacer(); toggle(i == 1 || (i == 2 && on)) }.frame(width: 118) } } }
        case "clean-keyboard": ZStack { VStack(spacing: 5) { HStack(spacing: 5) { ForEach(["Q", "W", "E", "R"], id: \.self) { key($0, 34) } }; HStack(spacing: 5) { ForEach(["A", "S", "D", "F"], id: \.self) { key($0, 34) } }.offset(x: 8) }; glyph("sparkles", 19).offset(x: on ? 40 : -36, y: 26) }
        case "dead-pixels": laptop { ZStack { HStack(spacing: 0) { Color.red; Color.green; Color.blue }; Rectangle().fill(.black).frame(width: 7, height: 7).offset(x: 20, y: -8); Circle().strokeBorder(.white, lineWidth: 3).frame(width: on ? 34 : 26).offset(x: 20, y: -8) } }
        case "display-control": laptop { VStack(spacing: 6) { says(on ? "Aa" : "Aa", on ? 38 : 26, .heavy).foregroundStyle(.white); Capsule().fill(.white.opacity(0.4)).frame(width: 66, height: 5).overlay(alignment: on ? .trailing : .center) { Circle().fill(.white).frame(width: 11) } } }
        case "mouse-fixes": ZStack { RoundedRectangle(cornerRadius: 28, style: .continuous).fill(.white).frame(width: 60, height: 96).shadow(color: .black.opacity(0.2), radius: 6, y: 4); Capsule().fill(tint).frame(width: 9, height: 24).offset(y: on ? -16 : -24); Image(systemName: "arrow.up.arrow.down").font(.system(size: 23, weight: .heavy)).foregroundStyle(tint).offset(x: 58) }
        case "damaged-app": ZStack { appTile(76, "bandage.fill").rotationEffect(.degrees(on ? 0 : -7)); glyph("checkmark", 16).offset(x: 40, y: 34) }
        case "reset-permissions": ZStack { HStack(spacing: 12) { ForEach(["camera.fill", "mic.fill", "folder.fill"], id: \.self) { n in Image(systemName: n).font(.system(size: 21, weight: .semibold)).foregroundStyle(.black.opacity(0.7)).frame(width: 46, height: 46).background(.white, in: .rect(cornerRadius: 11, style: .continuous)).shadow(color: .black.opacity(0.16), radius: 4, y: 3) } }.offset(y: -8); glyph("arrow.counterclockwise", 15).rotationEffect(.degrees(on ? -180 : 0)).offset(y: 36) }
        default: Image(systemName: tool.symbol).font(.system(size: 58, weight: .semibold)).symbolRenderingMode(.hierarchical).foregroundStyle(tint).scaleEffect(on ? 1.08 : 1)
        }
    }
}

/// Something that looks like a code without being one.
private struct Mosaic2: View {
    var body: some View {
        Canvas { c, s in
            let n = 13, k = s.width / Double(n)
            func eye(_ x: Int, _ y: Int) { c.fill(Path(CGRect(x: Double(x) * k, y: Double(y) * k, width: 4 * k, height: 4 * k)), with: .color(.black)); c.fill(Path(CGRect(x: (Double(x) + 0.8) * k, y: (Double(y) + 0.8) * k, width: 2.4 * k, height: 2.4 * k)), with: .color(.white)); c.fill(Path(CGRect(x: (Double(x) + 1.4) * k, y: (Double(y) + 1.4) * k, width: 1.2 * k, height: 1.2 * k)), with: .color(.black)) }
            for y in 0..<n { for x in 0..<n where !((x < 5 && y < 5) || (x > 7 && y < 5) || (x < 5 && y > 7)) && (x * 7 + y * 11 + x * y) % 5 < 2 { c.fill(Path(CGRect(x: Double(x) * k, y: Double(y) * k, width: k + 0.3, height: k + 0.3)), with: .color(.black)) } }
            eye(0, 0); eye(n - 4, 0); eye(0, n - 4)
        }
    }
}
