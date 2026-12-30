import AppKit
import Core
import Registry
import SwiftUI

extension History {
    /// Pictures and checks run on a pretend Mac, and leave the real list alone.
    static let shared = History(file: Finders.fixture == nil ? URL.applicationSupportDirectory.appending(path: "\(AppInfo.name)/activity.json") : nil)
}

/// What was made, day by day, with the week in one look at the top.
struct ActivityView: View {
    @ObservedObject var queue: JobQueue
    @ObservedObject var history = History.shared
    @State private var clearing = false
    var body: some View {
        let live = queue.jobs.filter { $0.isActive || $0.state != .undone && Calendar.current.isDateInToday($0.created) }, ids = Set(live.map(\.id)), past = history.records.filter { !ids.contains($0.id) }
        let days = Dictionary(grouping: past) { Calendar.current.startOfDay(for: $0.date) }, today = Calendar.current.startOfDay(for: .now)
        if live.isEmpty, past.isEmpty {
            ContentUnavailableView("Nothing yet", systemImage: "clock.arrow.circlepath", description: Text("Files you make show up here, ready to drag out or undo."))
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Week(records: history.records).padding(.bottom, 12)
                    if !live.isEmpty || days[today] != nil {
                        heading("Today")
                        ForEach(live) { JobRow(job: $0, roomy: true).modifier(Shelf()) }
                        ForEach(days[today] ?? []) { PastRow(record: $0).modifier(Shelf()) }
                    }
                    ForEach(days.keys.filter { $0 < today }.sorted(by: >), id: \.self) { day in
                        heading(Self.name(day)).padding(.top, 12)
                        ForEach(days[day] ?? []) { PastRow(record: $0).modifier(Shelf()) }
                    }
                }.padding(24).frame(maxWidth: 820).frame(maxWidth: .infinity)
            }.paper(Theme.color(.files))
            .toolbar { ToolbarItem { Button { clearing = true } label: { Label("Clear Activity", systemImage: "eraser") }.help("Clear this list. Your files stay where they are") } }
            .confirmationDialog("Clear this list?", isPresented: $clearing) { Button("Clear Activity") { queue.clearFinished(); history.clear() } } message: { Text("Your files stay where they are. You won’t be able to undo from here.") }
        }
    }
    private func heading(_ text: String) -> some View { Text(text).font(Theme.Text.heading).padding(.horizontal, 4) }
    static func name(_ day: Date) -> String {
        if Calendar.current.isDateInYesterday(day) { return "Yesterday" }
        return day > .now - 6 * 86_400 ? day.formatted(.dateTime.weekday(.wide)) : day.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
    private struct Shelf: ViewModifier { func body(content: Content) -> some View { content.padding(.leading, 10).padding(.trailing, 14).frame(minHeight: 66).card(12) } }
}

/// Seven days, today last.
private struct Week: View {
    let records: [History.Record]
    @State private var under: Date?
    var body: some View {
        let today = Calendar.current.startOfDay(for: .now), days = (0..<7).reversed().compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: today) }
        let per = days.map { day in records.filter { Calendar.current.isDate($0.date, inSameDayAs: day) } }, top = max(1, per.map { $0.reduce(0) { $0 + $1.outputs.count } }.max() ?? 1)
        let shown = under.flatMap { day in days.firstIndex(of: day).map { per[$0] } } ?? per.flatMap { $0 }, made = shown.reduce(0) { $0 + $1.outputs.count }, saved = shown.reduce(Int64(0)) { $0 + $1.saved }
        HStack(alignment: .bottom, spacing: 30) {
            VStack(alignment: .leading, spacing: 2) {
                Text(under.map { Calendar.current.isDateInToday($0) ? "Today" : ActivityView.name($0) } ?? "This week").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 7) { Text(made.formatted()).font(Theme.Text.outcome).monospacedDigit().contentTransition(.numericText(value: Double(made))); Text(made == 1 ? "file made" : "files made").font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary) }
                Text(saved > 0 ? "\(saved.bytes) smaller than they were" : "Your originals are where you left them").foregroundStyle(.secondary).monospacedDigit()
            }.accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            HStack(alignment: .bottom, spacing: 9) {
                ForEach(Array(days.enumerated()), id: \.element) { i, day in
                    let n = per[i].reduce(0) { $0 + $1.outputs.count }, now = i == 6
                    VStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(n == 0 ? AnyShapeStyle(Theme.well) : now || under == day ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color.accentColor.opacity(0.35))).frame(width: 26, height: n == 0 ? 6 : 12 + 52 * Double(n) / Double(top))
                        Text(day.formatted(.dateTime.weekday(.narrow))).font(.system(size: 11, weight: now ? .bold : .medium)).foregroundStyle(now ? .primary : .secondary)
                    }.frame(height: 88, alignment: .bottom).contentShape(.rect).onHover { under = $0 ? day : under == day ? nil : under }
                    .accessibilityElement(children: .ignore).accessibilityLabel(day.formatted(.dateTime.weekday(.wide))).accessibilityValue(n.of("file"))
                }
            }
        }.padding(.horizontal, 22).padding(.vertical, 18).card(16)
    }
}

/// Something made on an earlier visit. It can be found, dragged out and undone for as long as the file is where it was put.
private struct PastRow: View {
    let record: History.Record
    @EnvironmentObject var model: AppModel
    var body: some View {
        let there = record.outputs.first(where: \.isStillThere)?.url, tool = Tools.find(record.tool)
        HStack(spacing: 11) {
            if let there { Thumbnail(url: there, size: 50).frame(width: 62, height: 50) } else if let tool { ToolIcon(tool, size: 36).frame(width: 62) }
            VStack(alignment: .leading, spacing: 2) {
                Text(record.name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Text(line(tool, there != nil)).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if there != nil {
                HStack(spacing: 2) {
                    button("Undo. Moves the new file to the Trash", "arrow.uturn.backward") { do { try History.shared.undo(record) } catch { model.notice = error.localizedDescription } }
                    button("Show in Finder", "folder") { NSWorkspace.shared.activateFileViewerSelecting(record.outputs.filter(\.isStillThere).map(\.url)) }
                }
            }
        }.contentShape(.rect).onDrag { there.flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider() }.accessibilityElement(children: .contain)
    }
    private func line(_ tool: Tool?, _ there: Bool) -> String {
        [tool?.name, record.outputs.count > 1 ? "\(record.outputs.count) files" : nil, record.after < record.before ? "\(record.before.bytes) to \(record.after.bytes)" : record.after.bytes, there ? nil : "moved or deleted since"].compactMap { $0 }.joined(separator: ", ")
    }
    private func button(_ label: String, _ symbol: String, _ action: @escaping () -> Void) -> some View { Button(action: action) { Image(systemName: symbol).frame(width: 24, height: 24).contentShape(.rect) }.buttonStyle(.borderless).help(label).accessibilityLabel(label) }
}
