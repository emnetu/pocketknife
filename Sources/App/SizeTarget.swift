import Registry
import SwiftUI

/// "Get it under this": a size someone types, or one they pick. Every compress tool uses it.
/// `bytes` is nil while the words can't be read as a size, so a tool can hold its button back.
struct SizeTarget: View {
    var title = "Make it under"
    @Binding var bytes: Int64?
    /// How big it is now, when there's one file, or the biggest of several.
    var original: Int64?
    /// There are several files, and the size is for each of them.
    var several = false
    /// In bytes.
    var picks: [Int64] = [10_000_000, 25_000_000, 50_000_000]
    @State private var words = ""
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
            TextField("2.5 MB", text: $words)
                .textFieldStyle(.plain).font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit()
                .focused($typing).onSubmit(tidy)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Theme.field, in: .rect(cornerRadius: 10, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(typing ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Theme.edge), lineWidth: typing ? 2 : 1) }
                .accessibilityLabel(title).accessibilityHint("Type a size, such as 2.5 MB")
            VStack(spacing: 6) {
                ForEach(rows, id: \.self) { row in
                    HStack(spacing: 6) {
                        ForEach(row, id: \.self) { pick in
                            let on = bytes == pick
                            Button { bytes = pick; words = SizeWords.say(pick); typing = false } label: {
                                Text(SizeWords.say(pick)).font(.system(size: 12, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                                    .foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.primary)).frame(maxWidth: .infinity).frame(height: 28)
                                    .background(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Theme.well), in: .rect(cornerRadius: 8, style: .continuous)).contentShape(.rect)
                            }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }
            }
            if let note { Text(note).font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit().fixedSize(horizontal: false, vertical: true).contentTransition(.opacity) }
        }
        .onAppear { if let bytes { words = SizeWords.say(bytes) } }
        .onChange(of: words) { _, now in let read = SizeWords.bytes(now); if read != bytes { bytes = read } }
        .onChange(of: bytes) { _, now in if let now, SizeWords.bytes(words) != now { words = SizeWords.say(now) } }
        .onChange(of: typing) { _, now in if !now { tidy() } }
    }
    /// Four fit on a line. More make two, and each fills the width, so nothing looks missing.
    private var rows: [[Int64]] { picks.count <= 4 ? [picks] : [Array(picks.prefix((picks.count + 1) / 2)), Array(picks.dropFirst((picks.count + 1) / 2))] }
    /// "2.5mb" becomes "2.5 MB" once they've finished with it.
    private func tidy() { if let bytes { words = SizeWords.say(bytes) } }
    private var note: String? {
        guard let bytes else { return words.isEmpty ? "Type a size, or pick one." : "Type a size like 2.5 MB or 800 KB." }
        guard let original, original > 0 else { return nil }
        if several { return bytes >= original ? "They’re all smaller than this already." : "Each file lands just under this." }
        if bytes >= original { return "It’s already smaller, at \(SizeWords.say(original))." }
        return "From \(SizeWords.say(original)), about \(max(1, Int((1 - Double(bytes) / Double(original)) * 100)))% smaller."
    }
}
