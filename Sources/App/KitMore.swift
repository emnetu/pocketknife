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
                if tool.id == "trim-video" { film(156, 74) } else { sheet(156, 74) { wave(19, 50) } }
                HStack { Rectangle().fill(.black.opacity(0.5)).frame(width: on ? 44 : 24); Spacer(); Rectangle().fill(.black.opacity(0.5)).frame(width: on ? 44 : 34) }.frame(width: 156, height: 74).clipShape(.rect(cornerRadius: 7))
                RoundedRectangle(cornerRadius: 7).strokeBorder(Color(red: 1, green: 0.72, blue: 0.05), lineWidth: 6).frame(width: on ? 72 : 100, height: 86).offset(x: on ? 0 : -4)
            }
        case "extract-audio": ZStack { clip(104, 70, Color(red: 0.42, green: 0.5, blue: 0.78)).offset(x: -34, y: 8); big("music.note", 70, Color(red: 1, green: 0.45, blue: 0.6)).shadow(color: .black.opacity(0.3), radius: 4, y: 3).offset(x: on ? 56 : 48, y: on ? -14 : -4).rotationEffect(.degrees(on ? 6 : 0)) }
        case "convert-audio": ZStack { RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color(red: 0.2, green: 0.2, blue: 0.27)).frame(width: 142, height: 90).shadow(color: .black.opacity(0.25), radius: 5, y: 3); RoundedRectangle(cornerRadius: 5).fill(.white).frame(width: 118, height: 50).offset(y: -8); says("Side A", 12, .heavy).foregroundStyle(tint).offset(y: -24); Capsule().fill(Color(red: 0.2, green: 0.2, blue: 0.27)).frame(width: 84, height: 26).offset(y: 0); ForEach([-1.0, 1], id: \.self) { x in Image(systemName: "gearshape.fill").font(.system(size: 19)).foregroundStyle(.white).rotationEffect(.degrees(on ? 120 : 0)).offset(x: x * 27) }; chip("MP3").scaleEffect(1.2).offset(x: 58, y: 38) }
        case "compress-audio": Concertina(tint: tint, shut: on)
        case "clean-audio": ZStack { ForEach(0..<9, id: \.self) { i in Circle().fill(faint).frame(width: [7.0, 5, 8, 4, 6, 5, 7, 4, 6][i]).offset(x: [-80.0, -66, -72, -58, 62, 80, 72, 58, 84][i] * (on ? 1.18 : 1), y: [-18.0, 4, 26, -36, -34, -10, 14, 32, 38][i]).opacity(on ? 0.15 : 1) }; big("headphones", 92).scaleEffect(on ? 1.05 : 1) }
        case "mute-video": ZStack { big("speaker.slash.fill", 72, .white).scaleEffect(on ? 1.08 : 1) }
        case "change-speed": HStack(spacing: -10) { ForEach(0..<3, id: \.self) { i in big("play.fill", 62).opacity([0.3, 0.6, 1][i]).offset(x: Double(i) * (on ? 9 : 0)) } }.overlay(alignment: .bottomTrailing) { chip("2×", false).scaleEffect(1.25).offset(x: 14, y: 14) }
        case "resize-video": ZStack { RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(red: 0.13, green: 0.14, blue: 0.23)).frame(width: 118, height: 74).overlay { RoundedRectangle(cornerRadius: 4).fill(tint.opacity(0.75)).padding(6) }.offset(x: -26); RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color(red: 0.13, green: 0.14, blue: 0.23)).frame(width: 54, height: 100).overlay { RoundedRectangle(cornerRadius: 6).fill(.white).padding(5).overlay { big("play.fill", 19) } }.shadow(color: .black.opacity(0.25), radius: 5, y: 3).offset(x: on ? 44 : 52).rotationEffect(.degrees(on ? 0 : 5)) }
        case "merge-videos": ZStack { UnevenRoundedRectangle(cornerRadii: .init(bottomTrailing: 11, topTrailing: 11), style: .continuous).fill(Color(red: 0.13, green: 0.14, blue: 0.23)).frame(width: 74, height: 80).overlay { big("play.fill", 25, .white).offset(x: 9) }.offset(x: on ? 37 : 42); ZStack { UnevenRoundedRectangle(cornerRadii: .init(topLeading: 11, bottomLeading: 11), style: .continuous).fill(tint).frame(width: 74, height: 80).overlay { big("play.fill", 25, onTint).offset(x: -3) }; Circle().fill(tint).frame(width: 27).offset(x: 44) }.offset(x: on ? -37 : -42) }.shadow(color: .black.opacity(0.2), radius: 5, y: 3)
        case "replace-audio": ZStack { clip(134, 84).overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(red: 0.13, green: 0.14, blue: 0.23)).overlay { big("music.note", 50, Color(red: 1, green: 0.45, blue: 0.6)).scaleEffect(on ? 1.12 : 1) } }; glyph("arrow.triangle.2.circlepath", 18).rotationEffect(.degrees(on ? 180 : 0)).offset(x: 62, y: 36) }
        case "extract-frames": ZStack { ForEach(0..<3, id: \.self) { i in Still(subject: [.balloonLow, .balloon, .balloonHigh][i]).frame(width: 60, height: 54).clipped().padding(5).padding(.bottom, 13).background(.white, in: .rect(cornerRadius: 3)).shadow(color: .black.opacity(0.2), radius: 5, y: 3).rotationEffect(.degrees([-10, 2, 11][i])).offset(x: [-48.0, 0, 48][i] * (on ? 1.1 : 1), y: [6.0, -4, 8][i]) } }
        case "burn-subtitles": ZStack { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.black).frame(width: 156, height: 96).shadow(color: .black.opacity(0.3), radius: 5, y: 3); VStack(spacing: 3) { says("Hold on, who", 17).foregroundStyle(.white); says("let the cat in?", 17).foregroundStyle(Color(red: 1, green: 0.85, blue: 0.3)) }.offset(y: on ? 12 : 18); says("CC", 12, .heavy).foregroundStyle(.white.opacity(0.7)).offset(x: 58, y: -34) }
        case "download-video": ZStack { big("arrow.down", 66).offset(y: on ? -4 : -16); UnevenRoundedRectangle(cornerRadii: .init(bottomLeading: 15, bottomTrailing: 15), style: .continuous).stroke(tint, style: .init(lineWidth: 10, lineCap: .round)).frame(width: 118, height: 42).mask(alignment: .bottom) { Rectangle().padding(-8).padding(.top, 16) }.offset(y: 26) }
        case "record-audio": ZStack { ForEach(0..<2, id: \.self) { i in Circle().strokeBorder(tint.opacity([0.5, 0.25][i]), lineWidth: 5).frame(width: (i == 0 ? 92 : 120) * (on ? 1.06 : 1)) }; Circle().fill(tint).frame(width: 68).shadow(color: .black.opacity(0.2), radius: 5, y: 3); big("mic.fill", 34, .white) }
        case "media-info": VStack(alignment: .leading, spacing: 6) { ForEach([("4K", "3840 × 2160"), ("60", "frames/sec"), ("H.265", "02:14")], id: \.0) { a, b in HStack(spacing: 8) { says(a, 13, .heavy).foregroundStyle(onTint).frame(width: 48, height: 26).background(tint, in: .rect(cornerRadius: 7, style: .continuous)); says(b, 12.5, .semibold).foregroundStyle(.black.opacity(0.75)) }.padding(4).frame(width: 158, alignment: .leading).background(.white, in: .rect(cornerRadius: 10, style: .continuous)).shadow(color: .black.opacity(0.1), radius: 2, y: 1) } }
        case "transcribe": HStack(spacing: 10) { big("waveform", 46); VStack(alignment: .leading, spacing: 5) { ForEach([("0:01", "So, the plan"), ("0:04", "is lunch first")], id: \.0) { t, w in VStack(alignment: .leading, spacing: 1) { says(t, 9.5, .bold).foregroundStyle(tint); says(w, 13, .semibold).foregroundStyle(.black.opacity(0.8)) } } }.padding(10).background(.white, in: .rect(cornerRadius: 11, style: .continuous)).compositingGroup().shadow(color: .black.opacity(0.15), radius: 4, y: 2).offset(x: on ? 4 : 0) }
        case "text-to-speech": HStack(spacing: 13) { bubble("Hello there", false).scaleEffect(1.1); big("speaker.wave.3.fill", 48).scaleEffect(on ? 1.1 : 1) }
        case "convert-video": halves("MOV", "MP4", Color(red: 0.16, green: 0.2, blue: 0.32), tint)
        case "video-to-gif": ZStack { Circle().trim(from: 0.06, to: 0.9).stroke(tint, style: .init(lineWidth: 9, lineCap: .round)).frame(width: 104, height: 104).rotationEffect(.degrees(on ? 270 : -90)); says("GIF", 33, .black).foregroundStyle(tint) }
        default: pages
        }
    }

    @ViewBuilder private var pages: some View {
        switch tool.id {
        case "mark-up": ZStack { sheet(140, 96) { says("$24.90", 32, .heavy) }; Ellipse().trim(from: 0, to: on ? 1 : 0.94).stroke(.red, style: .init(lineWidth: 5.5, lineCap: .round)).frame(width: 128, height: 62).rotationEffect(.degrees(-6)); Image(systemName: "pencil").font(.system(size: 50, weight: .bold)).foregroundStyle(.red).shadow(color: .white, radius: 1.5).offset(x: on ? 76 : 70, y: on ? -26 : -32) }
        case "redact": sheet(168, 88) { VStack(alignment: .leading, spacing: 9) { HStack(spacing: 6) { says("Name", 15); RoundedRectangle(cornerRadius: 3).fill(.black).frame(width: on ? 84 : 66, height: 20) }; HStack(spacing: 6) { says("Card", 15); RoundedRectangle(cornerRadius: 3).fill(.black).frame(width: on ? 96 : 94, height: 20) } } }
        case "organize-pdf": HStack(spacing: 8) { ForEach([1, 3, 2], id: \.self) { n in sheet(48, 64, radius: 6) { says("\(n)", 29, .heavy).foregroundStyle(n == 3 ? tint : .black.opacity(0.75)) }.rotationEffect(.degrees(n == 3 ? -7 : 0)).offset(x: n == 3 && on ? 14 : 0, y: n == 3 ? (on ? -24 : -15) : 8) } }
        case "fill-sign": ZStack { sheet(152, 100) { VStack(alignment: .leading, spacing: 8) { ForEach(0..<2, id: \.self) { i in HStack(spacing: 7) { RoundedRectangle(cornerRadius: 3).strokeBorder(.black.opacity(0.45), lineWidth: 1.6).frame(width: 13, height: 13).overlay { if i == 0 || on { big("checkmark", 9.5) } }; line([84.0, 62][i]) } }; Text("Ana Lind").font(.custom("SnellRoundhand-Bold", size: 27)).foregroundStyle(.black.opacity(0.85)).fixedSize().frame(height: 29).padding(.top, 2); line(120, .black.opacity(0.4), 1.6) } }; Image(systemName: "pencil").font(.system(size: 38, weight: .bold)).foregroundStyle(tint).shadow(color: .white, radius: 1.5).offset(x: on ? 70 : 60, y: on ? 6 : 12) }
        case "searchable-pdf": ZStack { sheet(150, 98) { VStack(alignment: .leading, spacing: 8) { lines([116, 104, 120, 92, 112, 70], 9) } }; Circle().fill(.white).frame(width: 76).overlay { says("rent", 21).padding(.horizontal, 5).background(Color.yellow.opacity(0.75), in: .rect(cornerRadius: 3)).foregroundStyle(.black) }.overlay(Circle().strokeBorder(tint, lineWidth: 8)).background(alignment: .bottomTrailing) { Capsule().fill(tint).frame(width: 13, height: 36).rotationEffect(.degrees(-45)).offset(x: 15, y: 18) }.shadow(color: .black.opacity(0.2), radius: 5, y: 3).offset(x: on ? 26 : 10, y: -2) }
        case "pdf-to-word": ZStack { sheet(156, 62) { HStack(spacing: 3) { says("Edit me", 25, .semibold); Rectangle().fill(tint).frame(width: 3, height: 32).opacity(on ? 0.2 : 1) } }; says("W", 21, .black).foregroundStyle(.white).frame(width: 36, height: 36).background(Color(red: 0.13, green: 0.35, blue: 0.75), in: .rect(cornerRadius: 9, style: .continuous)).shadow(color: .black.opacity(0.2), radius: 3, y: 2).offset(x: 72, y: 32) }
        case "word-to-pdf": HStack(spacing: 10) { says("W", 34, .black).foregroundStyle(.white).frame(width: 62, height: 72).background(Color(red: 0.13, green: 0.35, blue: 0.75), in: .rect(cornerRadius: 11, style: .continuous)).shadow(color: .black.opacity(0.2), radius: 4, y: 3); big("arrow.right", 21); says("PDF", 23, .black).foregroundStyle(.white).frame(width: 62, height: 72).background(Color(red: 0.86, green: 0.24, blue: 0.2), in: .rect(cornerRadius: 11, style: .continuous)).shadow(color: .black.opacity(0.2), radius: 4, y: 3).scaleEffect(on ? 1.07 : 1) }
        case "office-to-pdf": ZStack { sheet(104, 72) { big("chart.pie.fill", 46, .orange) }.rotationEffect(.degrees(-5)).offset(x: -34, y: -10); sheet(104, 72) { Grid(horizontalSpacing: 3, verticalSpacing: 3) { ForEach(0..<4, id: \.self) { r in GridRow { ForEach(0..<4, id: \.self) { c in Rectangle().fill(r == 0 ? tint : c == 2 && r == 2 ? tint.opacity(0.45) : .black.opacity(0.1)).frame(width: 20, height: 12) } } } } }.rotationEffect(.degrees(4)).offset(x: on ? 40 : 34, y: 14) }
        case "crop-pdf": ZStack { page(76, 80); Path { p in p.move(to: .init(x: 22, y: 0)); p.addLine(to: .init(x: 22, y: 94)); p.addLine(to: .init(x: 124, y: 94)); p.move(to: .init(x: 0, y: 14)); p.addLine(to: .init(x: 102, y: 14)); p.addLine(to: .init(x: 102, y: 110)) }.stroke(tint, style: .init(lineWidth: 8, lineCap: .round, lineJoin: .round)).frame(width: 124, height: 110).scaleEffect(on ? 0.94 : 1) }
        case "lock-pdf", "unlock-pdf": if tool.id == "lock-pdf" { VStack(spacing: 6) { big("lock.fill", 62, .white).offset(y: on ? 3 : 0); says("• • • •", 22, .black).foregroundStyle(tint) } } else { big("key.fill", 72).rotationEffect(.degrees(on ? 45 : 0)) }
        case "convert-documents": Grid(horizontalSpacing: 7, verticalSpacing: 7) { GridRow { tag("DOCX", Color(red: 0.13, green: 0.35, blue: 0.75)); tag("HTML", Color(red: 0.9, green: 0.42, blue: 0.13)) }; GridRow { tag("MD", Color(red: 0.2, green: 0.2, blue: 0.27)); tag("TXT", Color(red: 0.44, green: 0.28, blue: 0.85)) } }.scaleEffect(on ? 1.05 : 1)
        case "web-to-pdf": sheet(156, 104, radius: 10) { VStack(spacing: 0) { HStack(spacing: 4) { ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0.opacity(0.85)).frame(width: 6) }; Capsule().fill(.black.opacity(0.1)).frame(height: 12).overlay { says("example.com", 8, .semibold).foregroundStyle(.black.opacity(0.6)) } }.padding(8); big("globe", 58).rotationEffect(.degrees(on ? 12 : 0)).frame(maxHeight: .infinity).padding(.bottom, 6) } }
        case "ask-document": ZStack { page(76, 100).offset(x: -34); bubble("Which day?", true).offset(x: 34, y: -28); bubble("The first.", false).offset(x: 40, y: on ? 8 : 12) }
        case "summarize": HStack(spacing: 9) { VStack(alignment: .leading, spacing: 5) { ForEach(0..<10, id: \.self) { i in line([48, 40, 48, 44, 48, 36, 48, 42, 48, 30][i], faint) } }; big("arrow.right", 17); sheet(84, 74, radius: 10) { VStack(alignment: .leading, spacing: 9) { ForEach([44.0, 52, 36], id: \.self) { w in HStack(spacing: 6) { Circle().fill(tint).frame(width: 9); line(w, .black.opacity(0.55), 6) } } } }.scaleEffect(on ? 1.07 : 1) }
        case "translate": ZStack { bubble("Good morning", false).scaleEffect(1.2).offset(x: -26, y: -24); bubble("Buenos días", true).scaleEffect(1.2).offset(x: on ? 22 : 28, y: 22) }
        case "extract-pages": page()
        case "split-pdf": ZStack { page(100, 104, lines: 6).mask(alignment: .leading) { Rectangle().frame(width: 50) }.offset(x: on ? -16 : -8).rotationEffect(.degrees(-3)); page(100, 104, lines: 6).mask(alignment: .trailing) { Rectangle().frame(width: 50) }.offset(x: on ? 16 : 8).rotationEffect(.degrees(3)); big("scissors", 46).rotationEffect(.degrees(-90)).offset(y: on ? -4 : 22).shadow(color: .white, radius: 2) }
        case "merge-pdfs": ZStack { ForEach(0..<3, id: \.self) { i in page(72, 94, [Color(red: 0.13, green: 0.35, blue: 0.75), Color(red: 0.86, green: 0.24, blue: 0.2), tint][i], lines: 5).rotationEffect(.degrees([-16.0, 15, 0][i] * (on ? 0.25 : 1))).offset(x: [-30.0, 30, 0][i] * (on ? 0.25 : 1), y: i == 2 ? 6 : 8) }; big("paperclip", 50, Color(red: 0.24, green: 0.27, blue: 0.36)).rotationEffect(.degrees(-8)).shadow(color: .white, radius: 1).offset(x: 16, y: -26) }
        case "images-to-pdf": ZStack { sheet(96, 108) { VStack(spacing: 6) { Still(subject: .flower).frame(width: 78, height: 38).clipShape(.rect(cornerRadius: 3)); Still(subject: .citrus).frame(width: 78, height: 38).clipShape(.rect(cornerRadius: 3)).offset(x: on ? 0 : 34, y: on ? 0 : 6).rotationEffect(.degrees(on ? 0 : 9)) } }; chip("PDF").scaleEffect(1.3).offset(x: -48, y: 42) }
        case "pdf-to-images": ZStack { page(124, 96, lines: 6).mask(alignment: .leading) { Slant(side: -1) }.offset(x: -4, y: on ? 7 : 4); still(124, 96, .fish).mask(alignment: .leading) { Slant(side: 1) }.offset(x: 4, y: on ? -7 : -4) }
        case "extract-text":
            ZStack {
                VStack(alignment: .leading, spacing: 5) { says("CAFÉ", 14, .black, code: true).frame(maxWidth: .infinity); ForEach([("2 Coffee", "7.00"), ("1 Bun", "3.50"), ("Total", "10.50")], id: \.0) { a, b in HStack { says(a, 10, .bold, code: true); Spacer(); says(b, 10, .bold, code: true) } } }.foregroundStyle(.black.opacity(0.8)).padding(12).padding(.bottom, 8).frame(width: 122).background(.white).mask { Zigzag() }.shadow(color: .black.opacity(0.2), radius: 5, y: 3)
                Capsule().fill(tint).frame(width: 150, height: 5).shadow(color: tint.opacity(0.7), radius: 6).offset(y: on ? 32 : 4)
            }
        case "scan-document": ZStack { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(red: 0.13, green: 0.14, blue: 0.23)).frame(width: 78, height: 116).shadow(color: .black.opacity(0.25), radius: 5, y: 3); page(48, 64, lines: 4).rotation3DEffect(.degrees(on ? 0 : 38), axis: (1, 0.2, 0)).rotationEffect(.degrees(on ? 0 : -8)); RoundedRectangle(cornerRadius: 4).strokeBorder(Color(red: 1, green: 0.85, blue: 0.2), lineWidth: 3).frame(width: 60, height: 76); Circle().strokeBorder(.white, lineWidth: 2).frame(width: 12).offset(y: 48) }
        default: filesAndWords
        }
    }
    private func tag(_ text: String, _ color: Color) -> some View { says(text, 16, .heavy).foregroundStyle(.white).frame(width: 74, height: 44).background(color, in: .rect(cornerRadius: 10, style: .continuous)).shadow(color: .black.opacity(0.15), radius: 3, y: 2) }
    private func bubble(_ text: String, _ mine: Bool) -> some View { says(text, 12, .semibold).foregroundStyle(mine ? onTint : .black.opacity(0.8)).padding(.horizontal, 10).frame(height: 28).background(mine ? tint : .white, in: .rect(cornerRadius: 12, style: .continuous)).shadow(color: .black.opacity(0.15), radius: 3, y: 2) }

    @ViewBuilder private var filesAndWords: some View {
        switch tool.id {
        case "storage-explorer":
            HStack(spacing: 4) { block(.purple.opacity(0.75), 62, 100); VStack(spacing: 4) { block(tint, 58, 56); HStack(spacing: 4) { block(.orange, 27, 40); block(.pink, 27, 40) } }; VStack(spacing: 4) { block(.teal, 30, 34); block(.gray, 30, 62) } }.scaleEffect(on ? 1.05 : 1)
        case "find-duplicates": HStack(spacing: 11) { still(64, 76, .face); says("=", 32, .black).foregroundStyle(tint); still(64, 76, .face).opacity(on ? 0.35 : 1) }
        case "free-up-space": ZStack { page(40, 50, lines: 3).rotationEffect(.degrees(on ? 24 : 12)).offset(x: 7, y: on ? -8 : -32); big("trash.fill", 66).shadow(color: .black.opacity(0.2), radius: 4, y: 3).offset(y: 14) }
        case "screenshot-sweep": ZStack { window(82, 58).rotationEffect(.degrees(-12)).offset(x: on ? -50 : -34, y: 8); window(82, 58).rotationEffect(.degrees(8)).offset(x: on ? 40 : 24, y: 12); window(82, 58).rotationEffect(.degrees(-2)).offset(y: -14); glyph("trash.fill", 15).offset(x: 58, y: 38) }
        case "archive-projects": ZStack { Image(systemName: "folder.fill").font(.system(size: 54, weight: .bold)).foregroundStyle(Theme.color(.docs)).overlay { says("</>", 17, .black, code: true).foregroundStyle(.white).offset(y: 5) }.shadow(color: .black.opacity(0.15), radius: 3, y: 2).offset(y: on ? -18 : -36); big("archivebox.fill", 76).shadow(color: .black.opacity(0.18), radius: 4, y: 3).offset(y: 24) }
        case "unzip": ZStack { still(50, 38, .balloon).rotationEffect(.degrees(12)).offset(x: 36, y: on ? -42 : -26); page(38, 50, .red.opacity(0.8), lines: 3).rotationEffect(.degrees(-12)).offset(x: -36, y: on ? -38 : -22); big("music.note", 32, Theme.color(.audio)).offset(y: on ? -46 : -34); big("shippingbox.fill", 72).offset(y: 24) }
        case "batch-rename": VStack(spacing: 8) { ForEach(1..<4, id: \.self) { i in HStack(spacing: 7) { says(["IMG_2041", "scan-7b", "DSC0077"][i - 1], 12, .semibold).foregroundStyle(faint).strikethrough().frame(width: 62, alignment: .trailing); big("arrow.right", 11); says("Trip \(i)", 15, .heavy).foregroundStyle(onTint).padding(.horizontal, 9).frame(height: 27).background(tint, in: .rect(cornerRadius: 8, style: .continuous)).scaleEffect(on ? 1.06 : 1) } } }
        case "organize-downloads": ZStack { ForEach(0..<3, id: \.self) { i in big(["photo.fill", "music.note", "doc.fill"][i], 24, [Theme.color(.images), Theme.color(.audio), Theme.color(.docs)][i]).offset(x: Double(i - 1) * 58, y: on ? 4 : -34); Image(systemName: "folder.fill").font(.system(size: 48)).foregroundStyle([Theme.color(.images), Theme.color(.audio), Theme.color(.docs)][i]).shadow(color: .black.opacity(0.18), radius: 3, y: 2).offset(x: Double(i - 1) * 58, y: 22) } }
        case "organize-mac": ZStack {
            // The branches first, then the folders on top of them.
            Path { p in p.move(to: .init(x: 34, y: 26)); p.addLine(to: .init(x: 34, y: 86)); p.addLine(to: .init(x: 66, y: 86)); p.move(to: .init(x: 34, y: 54)); p.addLine(to: .init(x: 66, y: 54)) }.stroke(tint, style: .init(lineWidth: 4, lineCap: .round, lineJoin: .round)).frame(width: 150, height: 104)
            big("folder.fill", 40).offset(x: -41, y: -32)
            ForEach(0..<2, id: \.self) { i in HStack(spacing: 7) { big("folder.fill", 27, [Theme.color(.docs), Theme.color(.audio)][i]); Capsule().fill(faint).frame(width: [44.0, 32][i], height: 7) }.frame(width: 90, alignment: .leading).rotationEffect(.degrees(on ? 0 : [-5.0, 4][i])).offset(x: 40, y: [2.0, 34][i]) }
        }
        case "rules": ZStack {
            // A belt that keeps running: files ride along it and drop into the folder.
            big("folder.fill", 58, Theme.color(.files)).shadow(color: .black.opacity(0.18), radius: 3, y: 2).offset(x: 62, y: 28)
            ForEach(0..<3, id: \.self) { i in page(27, 35, [Theme.color(.images), Theme.color(.docs), Theme.color(.audio)][i], lines: 2).rotationEffect(.degrees(i == 2 ? (on ? 34 : 14) : 0)).offset(x: [-72.0, -33, 10][i] + (on ? 16 : 0), y: i == 2 ? (on ? 0 : -15) : -17) }
            Capsule().fill(tint).frame(width: 118, height: 25).overlay { HStack(spacing: 12) { ForEach(0..<4, id: \.self) { _ in Circle().fill(.white).frame(width: 14).overlay { Capsule().fill(tint).frame(width: 9, height: 2.5) }.rotationEffect(.degrees(on ? 150 : 20)) } } }.shadow(color: .black.opacity(0.18), radius: 3, y: 2).offset(x: -34, y: 14)
            big("arrow.right", 17).offset(x: -34, y: 42)
        }
        case "ask": ZStack { bubble("Find my lease", true).offset(x: 24, y: -26); sheet(118, 42, radius: 12) { HStack(spacing: 9) { page(22, 29, lines: 2); lines([54, 36]) } }.offset(x: -12, y: on ? 18 : 22) }
        case "qr-code", "wifi-qr": if tool.id == "wifi-qr" { ZStack { big("wifi", 92).offset(x: -14, y: -4).scaleEffect(on ? 1.05 : 1); Mosaic2().frame(width: 38, height: 38).padding(5).background(.white, in: .rect(cornerRadius: 8, style: .continuous)).shadow(color: .black.opacity(0.2), radius: 4, y: 2).offset(x: 54, y: 30) } } else { ZStack { Mosaic2().frame(width: 72, height: 72).padding(8).background(.white, in: .rect(cornerRadius: 10, style: .continuous)).shadow(color: .black.opacity(0.18), radius: 5, y: 3); corners(on ? 118 : 126, on ? 98 : 104) } }
        case "screenshot": ZStack { RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(red: 0.12, green: 0.32, blue: 0.42)).frame(width: 164, height: 104).shadow(color: .black.opacity(0.2), radius: 5, y: 3); Rectangle().fill(Color(red: 0.75, green: 0.93, blue: 0.98)).frame(width: on ? 118 : 88, height: on ? 76 : 58).overlay(Rectangle().strokeBorder(.white, style: .init(lineWidth: 2.5, dash: [6, 4]))); big("camera.fill", 32).scaleEffect(on ? 1.15 : 1); big("plus", 24, .white).shadow(color: .black, radius: 1).offset(x: on ? 59 : 44, y: on ? 38 : 29) }
        case "capture-text": ZStack { RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(red: 0.13, green: 0.14, blue: 0.23)).frame(width: 154, height: 92).shadow(color: .black.opacity(0.25), radius: 5, y: 3); says("SALE", 40, .black).foregroundStyle(.white).padding(.horizontal, 8).background(tint.opacity(on ? 0.95 : 0.7), in: .rect(cornerRadius: 3)); ForEach([-1.0, 1], id: \.self) { x in Capsule().fill(.white).frame(width: 3.5, height: 56).overlay(alignment: x < 0 ? .top : .bottom) { Circle().fill(.white).frame(width: 12).offset(y: x * 5) }.offset(x: x * 60) } }
        case "color-picker": ZStack { Canvas { c, s in for y in 0..<7 { for x in 0..<7 { let k = s.width / 7; c.fill(Path(CGRect(x: Double(x) * k, y: Double(y) * k, width: k + 0.4, height: k + 0.4)), with: .color(Color(hue: (Double(x) * 0.11 + Double(y) * 0.035).truncatingRemainder(dividingBy: 1), saturation: 0.45 + Double(y) * 0.08, brightness: 0.98 - Double(y) * 0.05))) } } }.frame(width: 104, height: 104).clipShape(.circle).overlay(Circle().strokeBorder(.white, lineWidth: 7)).shadow(color: .black.opacity(0.3), radius: 6, y: 4).rotationEffect(.degrees(on ? 20 : 0)); Rectangle().strokeBorder(.white, lineWidth: 3).frame(width: 17, height: 17).shadow(color: .black, radius: 1); says("#46C7A5", 13, .bold, code: true).foregroundStyle(.black.opacity(0.8)).padding(.horizontal, 9).frame(height: 25).background(.white, in: .capsule).shadow(color: .black.opacity(0.2), radius: 3, y: 2).offset(x: 48, y: 42) }
        case "coordinate-picker": ZStack { big("scope", 104).scaleEffect(on ? 0.92 : 1); chip("640, 418", false).scaleEffect(1.15).offset(x: 46, y: 40) }
        case "word-counter": VStack(spacing: 0) { says(on ? "1,250" : "1,248", 50, .heavy).foregroundStyle(.white); says("words", 16).foregroundStyle(tint) }
        case "case-converter": HStack(spacing: 10) { key("a", 52); Image(systemName: "arrow.right").font(.system(size: 17, weight: .heavy)).foregroundStyle(tint); key("A", 52).offset(y: on ? -4 : 0) }
        case "clean-links": big("link", 92).rotationEffect(.degrees(on ? 12 : 0))
        case "lorem-ipsum": big("paragraphsign", 92).offset(x: on ? 4 : 0)
        case "unicode-inspector": ZStack { key("ñ", 90).offset(y: -5); chip("U+00F1").scaleEffect(1.15).offset(x: 42, y: on ? 36 : 42) }
        case "zip": ZStack { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(tint).frame(width: 132, height: 100).shadow(color: .black.opacity(0.2), radius: 5, y: 3); VStack(spacing: 3) { ForEach(0..<10, id: \.self) { i in RoundedRectangle(cornerRadius: 1.5).fill(.white.opacity(0.9)).frame(width: 13, height: 6).offset(x: i % 2 == 0 ? -6 : 6) } }; RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(red: 1, green: 0.8, blue: 0.25)).frame(width: 26, height: 36).overlay { Capsule().fill(.black.opacity(0.35)).frame(width: 7, height: 15).offset(y: 5) }.shadow(color: .black.opacity(0.25), radius: 3, y: 2).offset(y: on ? -28 : 6) }
        default: code
        }
    }
    private func block(_ color: Color, _ w: Double, _ h: Double) -> some View { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(color.gradient).frame(width: w, height: h) }

    @ViewBuilder private var code: some View {
        switch tool.id {
        case "developer": HStack(spacing: 8) { ForEach(["{ }", "#", ".*"], id: \.self) { c in sheet(50, 62, radius: 10) { says(c, 20, .heavy, code: true).foregroundStyle(c == "#" ? .orange : c == ".*" ? .pink : tint) }.offset(y: on ? (c == "#" ? -5 : 3) : 0) } }
        case "json-formatter": HStack(spacing: on ? 34 : 18) { says("{", 92, .bold); says("}", 92, .bold) }.foregroundStyle(tint).offset(y: -8)
        case "csv-json": sheet(138, 96, radius: 10) { Grid(horizontalSpacing: 3, verticalSpacing: 3) { ForEach(0..<4, id: \.self) { r in GridRow { ForEach(0..<3, id: \.self) { c in RoundedRectangle(cornerRadius: 2.5).fill(r == 0 ? tint : c == 1 && r == 2 && on ? tint.opacity(0.45) : .black.opacity(0.1)).frame(width: 40, height: 19) } } } } }
        case "base64": ZStack { RoundedRectangle(cornerRadius: 20, style: .continuous).fill(tint).frame(width: 104, height: 96).shadow(color: .black.opacity(0.2), radius: 5, y: 3); says("64", 58, .black).foregroundStyle(onTint) }.rotationEffect(.degrees(on ? 0 : -5))
        case "hash-generator": big("touchid", 104).scaleEffect(on ? 1.06 : 1)
        case "uuid-generator": big("barcode", 92, .white).scaleEffect(x: on ? 1.2 : 1.1, y: 1)
        case "password-generator": VStack(spacing: 4) { big("key.horizontal.fill", 72).offset(x: on ? 5 : 0); says("* * * *", 30, .black).foregroundStyle(tint).frame(height: 20) }
        case "timestamp-converter": ZStack { Circle().fill(.white).frame(width: 104).overlay(Circle().strokeBorder(tint, lineWidth: 9)).shadow(color: .black.opacity(0.18), radius: 5, y: 3); Capsule().fill(.black.opacity(0.8)).frame(width: 6, height: 30).offset(y: -13); Capsule().fill(tint).frame(width: 5, height: 36).offset(y: -16).rotationEffect(.degrees(on ? 150 : 110)); Circle().fill(.black.opacity(0.8)).frame(width: 11) }
        case "jwt-decoder": big("ticket.fill", 96).rotationEffect(.degrees(on ? 0 : -12))
        case "diff-checker": HStack(spacing: on ? 14 : 5) { ForEach(["minus", "plus"], id: \.self) { s in RoundedRectangle(cornerRadius: 13, style: .continuous).fill(s == "minus" ? Color(red: 0.9, green: 0.3, blue: 0.3) : Color(red: 0.2, green: 0.64, blue: 0.36)).frame(width: 68, height: 92).overlay { big(s, 38, .white) } } }.shadow(color: .black.opacity(0.18), radius: 5, y: 3)
        case "regex-tester": HStack(spacing: 8) { Circle().fill(tint).frame(width: 22).offset(y: 22); big("asterisk", 84).rotationEffect(.degrees(on ? 60 : 0)) }
        default: mac
        }
    }

    @ViewBuilder private var mac: some View {
        switch tool.id {
        case "slow-mac": ZStack { VStack(spacing: 0) { Spacer(); Capsule().fill(.white.opacity(0.85)).frame(width: 150, height: 7) }.frame(height: 92); big("tortoise.fill", 74, Theme.pair(0x3E8F3A, 0x8FD67F)).offset(x: on ? 12 : -8, y: 10); ForEach(0..<3, id: \.self) { i in RoundedRectangle(cornerRadius: 6, style: .continuous).fill([Color.blue, .pink, .orange][i].gradient).overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.white, lineWidth: 2)).frame(width: 27, height: 27).rotationEffect(.degrees([-9.0, 5, 12][i])).shadow(color: .black.opacity(0.18), radius: 3, y: 2).offset(x: [-34.0, -8, 17][i] + (on ? 12 : -8), y: on ? [-52.0, -62, -52][i] : [-32.0, -39, -31][i]) } }
        case "keep-awake": ZStack { big("cup.and.saucer.fill", 74, Theme.pair(0x6B452B, 0xD9A878)).offset(y: 14); HStack(spacing: 11) { ForEach(0..<3, id: \.self) { i in Capsule().fill(.white.opacity(0.85)).frame(width: 5, height: [16.0, 23, 16][i]).offset(y: on ? -6 : 0) } }.offset(x: -4, y: -42) }
        case "presentation-mode": VStack(spacing: 0) { Capsule().fill(Color(red: 0.13, green: 0.14, blue: 0.23)).frame(width: 156, height: 8); Rectangle().fill(.white).frame(width: 142, height: 80).overlay { HStack(alignment: .bottom, spacing: 9) { ForEach([22.0, 36, 54], id: \.self) { h in RoundedRectangle(cornerRadius: 3).fill(tint).frame(width: 19, height: on ? h * 1.12 : h) } } }.shadow(color: .black.opacity(0.18), radius: 5, y: 3); Rectangle().fill(Color(red: 0.13, green: 0.14, blue: 0.23)).frame(width: 5, height: 17) }
        case "clipboard-history": ZStack { ForEach(0..<3, id: \.self) { i in sheet(96, 58) { if i == 2 { lines([62, 70, 40]) } else { Color.white } }.scaleEffect(0.84 + Double(i) * 0.08).offset(y: Double(2 - i) * (on ? -22 : -15) + 14) }; glyph("doc.on.clipboard", 13).offset(x: 48, y: 40) }
        case "eject-disks": VStack(spacing: 8) { Image(systemName: "eject.fill").font(.system(size: 36)).foregroundStyle(tint).offset(y: on ? -5 : 0); RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white).frame(width: 112, height: 34).overlay(alignment: .trailing) { Circle().fill(.green).frame(width: 7).padding(12) }.shadow(color: .black.opacity(0.18), radius: 5, y: 3) }
        case "battery-health": HStack(spacing: 3) { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white, lineWidth: 6).frame(width: 128, height: 64).background(alignment: .leading) { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.green.gradient).frame(width: on ? 108 : 94, height: 44).padding(.leading, 10) }.overlay { says("88%", 21, .heavy).foregroundStyle(.white).shadow(color: .black.opacity(0.3), radius: 1) }; Capsule().fill(.white).frame(width: 7, height: 24) }.shadow(color: .black.opacity(0.14), radius: 4, y: 2)
        case "network-speed": dial(on ? 0.86 : 0.62, "wifi")
        case "disk-speed": ZStack { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white).frame(width: 118, height: 104).shadow(color: .black.opacity(0.3), radius: 5, y: 3); Circle().fill(Color(red: 0.75, green: 0.79, blue: 0.86).gradient).frame(width: 88).overlay(Circle().strokeBorder(.black.opacity(0.12), lineWidth: 11).padding(12)).overlay(Circle().fill(.white).frame(width: 17)).offset(x: -6); Capsule().fill(tint).frame(width: 9, height: 62).rotationEffect(.degrees(on ? -28 : -52), anchor: .bottom).offset(x: 45, y: 11); Circle().fill(tint).frame(width: 19).offset(x: 45, y: 39) }
        case "uninstall-app": ZStack { appTile(66).offset(x: -16, y: -6); ForEach(0..<3, id: \.self) { i in page(24, 31, lines: 2).rotationEffect(.degrees(Double(i) * 9 - 9)).offset(x: 34 + Double(i) * (on ? 20 : 15), y: 16 - Double(i) * 9) }; glyph("trash.fill", 14).offset(x: -46, y: 34) }
        case "startup-items": ZStack { big("power", 80).scaleEffect(on ? 1.06 : 1); ForEach(0..<3, id: \.self) { i in RoundedRectangle(cornerRadius: 9, style: .continuous).fill([Color.blue, .green, .pink][i].gradient).frame(width: 32, height: 32).overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.white, lineWidth: 2)).shadow(color: .black.opacity(0.2), radius: 3, y: 2).offset(x: [-58.0, 58, 42][i], y: [22.0, -28, 34][i]) } }
        case "hidden-settings": ZStack { sheet(144, 104, radius: 11) { VStack(spacing: 9) { ForEach(0..<3, id: \.self) { i in HStack { line([62.0, 48, 70][i], .black.opacity(0.35), 6); Spacer(); toggle(i == 1 ? on : i == 0) }.padding(.horizontal, 14).opacity(i == 2 && !on ? 0.3 : 1) } } }; glyph("eye.fill", 17).offset(x: 70, y: 42) }
        case "clean-keyboard": ZStack { VStack(spacing: 5) { HStack(spacing: 5) { ForEach(["Q", "W", "E", "R"], id: \.self) { key($0, 38) } }; HStack(spacing: 5) { ForEach(["A", "S", "D", "F"], id: \.self) { key($0, 38) } }.offset(x: 8) }; ZStack { ForEach(0..<5, id: \.self) { i in Circle().fill(tint.opacity(0.78)).overlay(Circle().strokeBorder(.white, lineWidth: 2.5)).overlay(alignment: .topLeading) { Circle().fill(.white.opacity(0.9)).frame(width: [11.0, 8, 6, 5, 4][i]).padding([10.0, 7, 5, 4, 3][i]) }.frame(width: [52.0, 36, 26, 20, 15][i]).offset(x: [0.0, -34, 28, -16, 14][i], y: [6.0, 20, -26, -26, 38][i]) } }.offset(x: on ? 20 : 42, y: 8) }
        case "dead-pixels": ZStack { HStack(spacing: 0) { Color.red; Color.green; Color.blue }.frame(width: 168, height: 100).clipShape(.rect(cornerRadius: 9, style: .continuous)); Rectangle().fill(.black).frame(width: 9, height: 9).offset(x: 34, y: -10); Circle().strokeBorder(.white, lineWidth: 5).frame(width: on ? 52 : 42).offset(x: 34, y: -10) }
        case "display-control": laptop { VStack(spacing: 6) { says(on ? "Aa" : "Aa", on ? 38 : 26, .heavy).foregroundStyle(.white); Capsule().fill(.white.opacity(0.4)).frame(width: 66, height: 5).overlay(alignment: on ? .trailing : .center) { Circle().fill(.white).frame(width: 11) } } }
        case "mouse-fixes": ZStack { RoundedRectangle(cornerRadius: 28, style: .continuous).fill(.white).frame(width: 60, height: 96).shadow(color: .black.opacity(0.2), radius: 6, y: 4); Capsule().fill(tint).frame(width: 9, height: 24).offset(y: on ? -16 : -24); Image(systemName: "arrow.up.arrow.down").font(.system(size: 23, weight: .heavy)).foregroundStyle(tint).offset(x: 58) }
        case "damaged-app": ZStack { RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(red: 0.25, green: 0.52, blue: 0.95).gradient).frame(width: 92, height: 92).shadow(color: .black.opacity(0.2), radius: 5, y: 3); big("bandage.fill", 56, .white).rotationEffect(.degrees(on ? 0 : -14)) }
        case "reset-permissions": ZStack { HStack(spacing: 12) { ForEach(["camera.fill", "mic.fill", "folder.fill"], id: \.self) { n in Image(systemName: n).font(.system(size: 21, weight: .semibold)).foregroundStyle(.black.opacity(0.7)).frame(width: 46, height: 46).background(.white, in: .rect(cornerRadius: 11, style: .continuous)).compositingGroup().shadow(color: .black.opacity(0.16), radius: 4, y: 3) } }.offset(y: -8); glyph("arrow.counterclockwise", 15).rotationEffect(.degrees(on ? -180 : 0)).offset(y: 36) }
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

/// A receipt's torn edge.
private struct Zigzag: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path(); p.move(to: .zero); p.addLine(to: .init(x: r.maxX, y: 0)); p.addLine(to: .init(x: r.maxX, y: r.maxY - 6))
        let step = r.width / 14; for i in 0..<14 { p.addLine(to: .init(x: r.maxX - step * (Double(i) + 0.5), y: i % 2 == 0 ? r.maxY : r.maxY - 6)) }
        p.addLine(to: .init(x: 0, y: r.maxY - 6)); p.closeSubpath(); return p
    }
}

/// Something that makes sound and is there to be squeezed.
struct Concertina: View {
    let tint: Color, shut: Bool
    private let wood = Color(red: 0.78, green: 0.2, blue: 0.24), folds = 8
    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                end(left: true)
                ZStack { ForEach(0..<folds, id: \.self) { i in Fold(i: i, of: folds).fill(i % 2 == 0 ? Color(red: 1, green: 0.95, blue: 0.86) : Color(red: 0.93, green: 0.78, blue: 0.62)) } }.frame(width: shut ? 40 : 76, height: 78)
                end(left: false)
            }.shadow(color: .black.opacity(0.22), radius: 6, y: 4)
            ForEach([-1.0, 1], id: \.self) { side in
                Image(systemName: side < 0 ? "chevron.compact.right" : "chevron.compact.left").font(.system(size: 34, weight: .heavy)).foregroundStyle(tint).offset(x: side * (shut ? 66 : 84))
            }
        }
    }
    private func end(left: Bool) -> some View {
        UnevenRoundedRectangle(topLeadingRadius: left ? 14 : 4, bottomLeadingRadius: left ? 14 : 4, bottomTrailingRadius: left ? 4 : 14, topTrailingRadius: left ? 4 : 14, style: .continuous).fill(wood).frame(width: 30, height: 90)
            .overlay { VStack(spacing: 8) { ForEach(0..<4, id: \.self) { _ in Circle().fill(.white).frame(width: 10) } } }
    }
    /// One leaf of the bellows, tall at one edge and short at the other.
    private struct Fold: Shape {
        let i: Int, of: Int
        func path(in r: CGRect) -> Path {
            let w = r.width / Double(of), x = r.minX + Double(i) * w, dip = 8.0, a = i % 2 == 0 ? dip : 0, b = i % 2 == 0 ? 0 : dip
            return Path { p in p.move(to: .init(x: x, y: r.minY + a)); p.addLine(to: .init(x: x + w + 0.3, y: r.minY + b)); p.addLine(to: .init(x: x + w + 0.3, y: r.maxY - b)); p.addLine(to: .init(x: x, y: r.maxY - a)); p.closeSubpath() }
        }
    }
}
