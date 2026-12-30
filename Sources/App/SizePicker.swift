import Core
import Registry
import SwiftUI

/// The size a file has to end up under: typed, or picked.
struct SizePicker: View {
    /// Stands for something typed that isn't a size, which no tool accepts, so nothing can start on it.
    static let unclear = SettingValue.number(-1)
    let title: String, picks: [Double]
    @Binding var value: SettingValue
    /// The size of each file it will work on.
    var files: [Int64] = []
    @State private var text = ""
    @FocusState private var typing: Bool

    private var chosen: Double? { value.number.flatMap { $0 > 0 ? $0 : nil } }
    private func helps(_ size: Double) -> Bool { files.isEmpty || files.contains { $0 >= TargetSize.bytes(size) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).fontWeight(.medium)
            TextField(title, text: $text, prompt: Text("2.5 MB")).textFieldStyle(.roundedBorder).controlSize(.large).font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit().labelsHidden().focused($typing).accessibilityLabel(title)
                .onSubmit(settle)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(picks, id: \.self) { size in
                    let on = chosen == size, helps = helps(size)
                    Button { typing = false; value = .number(size); text = TargetSize.words(size) } label: {
                        Text(TargetSize.words(size)).font(.system(size: 12.5, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity).frame(height: 30)
                            .foregroundStyle(on ? .white : .primary).background(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Theme.well), in: .rect(cornerRadius: 9, style: .continuous)).contentShape(.rect)
                    }
                    .buttonStyle(.plain).disabled(!helps).opacity(helps || on ? 1 : 0.4)
                    .help(helps ? "" : files.count == 1 ? "This file is already smaller than \(TargetSize.words(size))" : "These files are already smaller than \(TargetSize.words(size))").accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            if let hint { Text(hint).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .onAppear(perform: show)
        .onChange(of: value) { show() }
        .onChange(of: text) { let size = TargetSize.parse(text); if size != chosen { value = size.map(SettingValue.number) ?? Self.unclear } }
        .onChange(of: typing) { if !typing { settle() } }
    }
    private var hint: String? {
        if chosen == nil { return "Type a size, such as 2.5 MB." }
        return files.count > 1 ? "Each file lands just under this." : nil
    }
    /// Follows a choice made elsewhere, without touching what's being typed.
    private func show() { if let chosen, TargetSize.parse(text) != chosen { text = TargetSize.words(chosen) } }
    /// "10" becomes "10 MB" once typing is over.
    private func settle() { if let chosen { text = TargetSize.words(chosen) } }
}
