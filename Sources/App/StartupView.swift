import AppKit
import Core
import Registry
import SwiftUI

/// What starts by itself: first what nobody seems to use, then the rest with the heaviest on top.
struct StartupView: View {
    @ObservedObject private var model = StartupModel.shared
    @State private var showsRest = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        GeometryReader { room in ScrollView {
            Group {
                if let report = model.report { page(report) }
                else { VStack(spacing: 14) { ProgressView().controlSize(.large); Text("Looking at what starts by itself").font(.system(size: 17, weight: .semibold)) }.frame(minHeight: room.size.height - 64) }
            }.frame(maxWidth: 680).padding(32).frame(maxWidth: .infinity)
        }.scrollBounceBehavior(.basedOnSize) }
        .animation(still ? nil : Theme.quick, value: model.report).animation(still ? nil : Theme.quick, value: model.order)
        .task { while !Task.isCancelled { await model.look(); try? await Task.sleep(for: .seconds(20)) } }
        .onDisappear { model.forget() }
    }

    private func page(_ report: StartupReport) -> some View {
        let choices = report.choices(by: model.order), leading = choices.isEmpty ? StartupReport.sort(report.unused, by: model.order) : choices
        let rest = report.kept.filter { one in !choices.contains { $0.id == one.id } }
        return VStack(alignment: .leading, spacing: 22) {
            VStack(spacing: 6) {
                Text(report.headline).font(.system(size: 28, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                Text(report.detail).font(.system(size: 15)).foregroundStyle(.secondary)
            }.multilineTextAlignment(.center).frame(maxWidth: .infinity)
            if let problem = model.problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.alert).fixedSize(horizontal: false, vertical: true) }
            if let last = model.last { result(last.use, last.on) }
            if !leading.isEmpty { card(leading, advised: true) }
            if report.isLearning, !(report.unused + report.kept).isEmpty { Text("Suggestions get better once \(AppInfo.name) has seen two weeks of use.").font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity) }
            if !rest.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(leading.isEmpty ? "Starts by itself" : "Everything else").font(Theme.Text.heading)
                        Spacer()
                        Picker("Sort by", selection: $model.order) { ForEach(StartupReport.Order.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).fixedSize()
                    }.padding(.horizontal, 4)
                    card(StartupReport.sort(rest, by: model.order))
                }
            }
            if !report.off.isEmpty {
                VStack(alignment: .leading, spacing: 10) { Text("Turned off").font(Theme.Text.heading).padding(.horizontal, 4); card(StartupReport.sort(report.off, by: model.order)) }
            }
            if !report.notStarted.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Button { showsRest.toggle() } label: {
                        HStack(spacing: 6) { Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).rotationEffect(.degrees(showsRest ? 90 : 0)); Text("macOS didn’t start \(report.notStarted.count == 1 ? "1 other" : "\(report.notStarted.count) others")").font(Theme.Text.heading) }.contentShape(.rect)
                    }.buttonStyle(.plain).padding(.horizontal, 4)
                    if showsRest {
                        Text("They’re set up on this Mac, but not since you logged in. System Settings may have them turned off.").font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 4)
                        card(StartupReport.sort(report.notStarted, by: model.order))
                    }
                }
            }
            VStack(spacing: 6) {
                Text("Changes count from your next login. Some apps are only listed in System Settings.").font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Open Login Items Settings") { settings() }.buttonStyle(.link).font(.system(size: 13))
            }.frame(maxWidth: .infinity)
        }
    }
    private func settings() { if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") { NSWorkspace.shared.open(url) } }

    private func result(_ use: StartupUse, _ on: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).foregroundStyle(.green).accessibilityHidden(true)
            Text(on ? "“\(use.name)” starts again from your next login." : "“\(use.name)” won’t start at your next login.").fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Undo") { model.undo() }
            Button { model.forget() } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 22, height: 22).contentShape(.rect) }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Close")
        }.padding(14).card()
    }

    private func card(_ list: [StartupUse], advised: Bool = false) -> some View {
        VStack(spacing: 0) {
            ForEach(list) { use in
                row(use, advised).padding(.horizontal, 16).padding(.vertical, advised ? 13 : 10)
                if use.id != list.last?.id { Divider().padding(.leading, 62) }
            }
        }.card()
    }
    private func row(_ use: StartupUse, _ advised: Bool) -> some View {
        HStack(spacing: 14) {
            StartupIcon(app: use.app)
            VStack(alignment: .leading, spacing: 2) {
                Text(use.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(use.advice ?? use.note).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading).help(use.about)
            if use.state == .on { figures(use) }
            control(use, advised).frame(width: 82, alignment: .trailing).disabled(model.changing.contains(use.id))
        }
    }
    @ViewBuilder private func control(_ use: StartupUse, _ advised: Bool) -> some View {
        if use.state == .notStarted { EmptyView() }
        else if !use.item.canSwitch { Button("Settings…") { settings() }.controlSize(.small).help("macOS only lets you switch this in System Settings").accessibilityLabel("Switch \(use.name) in System Settings") }
        else if advised { Button("Turn Off") { model.set(use, on: false) }.accessibilityLabel("Turn off \(use.name)") }
        else { Toggle("On", isOn: Binding { use.item.isOn } set: { model.set(use, on: $0) }).toggleStyle(.switch).controlSize(.small).labelsHidden().accessibilityLabel(use.name) }
    }
    private func figures(_ use: StartupUse) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            if let memory = use.memory {
                Text((use.isEstimate ? "~" : "") + memory.bytes).font(.system(size: 14, weight: .semibold, design: .rounded)).monospacedDigit().help(use.isEstimate ? "An estimate. macOS says little about programs that run for the whole Mac." : "What it’s using now, with its helpers")
                if let cores = use.processor { Text(cores < 0.01 ? "Under 1% of a core" : "\(Int((cores * 100).rounded()))% of a core").font(.system(size: 11)).monospacedDigit().foregroundStyle(cores >= 0.25 ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary)).help("On average since it started") }
            } else { Text("Not running").font(.system(size: 12)).foregroundStyle(.tertiary) }
        }.frame(width: 118, alignment: .trailing).accessibilityElement(children: .combine)
    }
}

private struct StartupIcon: View {
    let app: URL?
    var body: some View {
        if let app, FileManager.default.fileExists(atPath: app.path) { Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 32, height: 32).accessibilityHidden(true) }
        else { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.pair(0x3B4048, 0x4A505A).gradient).overlay { Image(systemName: "gearshape.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white) }.frame(width: 28, height: 28).frame(width: 32, height: 32).accessibilityHidden(true) }
    }
}

extension StartupReport {
    var headline: String { unused.isEmpty && kept.isEmpty ? "Nothing starts by itself" : unused.isEmpty && !choices(by: .memory).isEmpty ? "Do you need \(choices(by: .memory).count == 1 ? "this" : "these") at startup?" : unused.isEmpty ? "Nothing stands out to turn off" : unused.count == 1 ? "1 you don’t seem to use" : "\(unused.count) you don’t seem to use" }
    /// How many start, and what the running ones use together.
    var detail: String {
        let on = unused + kept, running = on.filter(\.isRunning), memory = running.reduce(0) { $0 + ($1.memory ?? 0) }
        guard !on.isEmpty else { return "What you add later shows up here." }
        return "\(on.count.of("program")) \(on.count == 1 ? "starts" : "start") by \(on.count == 1 ? "itself" : "themselves")" + (running.isEmpty ? "." : ", using \(memory.bytes) right now.") + (choices(by: .memory).isEmpty ? "" : "\nThe heaviest you can turn off come first. It’s your choice.")
    }
}
extension StartupUse {
    /// The technical side, for whoever holds the pointer still.
    var about: String {
        let when = item.startsAtLogin ? "Starts at login" : item.every.map { $0 >= 86_400 ? "Runs on a schedule" : $0 >= 7_200 ? "Runs every \(Int($0 / 3_600)) hours" : $0 >= 3_600 ? "Runs every hour" : "Runs every \(max(1, Int($0 / 60))) minutes" } ?? "Starts when another program needs it"
        return "\(when). \(item.reach.rawValue).\n\(item.label)"
    }
}
