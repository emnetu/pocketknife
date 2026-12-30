import Core
import Registry
import SwiftUI

/// What's slowing the Mac, and what can go. First the answer and one button, then the whole list for whoever wants to look.
struct SlowView: View {
    @ObservedObject var slow = SlowModel.shared
    @State private var asking: Running?
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Group {
            if !slow.isReady { VStack(spacing: 14) { ProgressView().controlSize(.large); Text("Looking at what’s running").font(.system(size: 17, weight: .semibold)) }.frame(maxWidth: .infinity, maxHeight: .infinity) }
            else if slow.showsList { review } else { answer }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).paper(Theme.color(.mac))
        .animation(still ? nil : Theme.quick, value: slow.showsList).animation(still ? nil : Theme.quick, value: slow.step)
        .onAppear { slow.appear() }.onDisappear { slow.disappear() }
        .confirmationDialog("Quit “\(asking?.name ?? "")”?", isPresented: Binding { asking != nil } set: { if !$0 { asking = nil } }, presenting: asking) { one in
            Button("Quit \(one.name)", role: .destructive) { slow.quitOne(one) }
        } message: { one in Text("\(one.reason) Whatever relies on it stops working, and it may start again by itself.") }
    }

    // MARK: The answer

    private var answer: some View {
        GeometryReader { room in ScrollView {
            VStack(spacing: 22) {
                SlowResult(slow: slow)
                VStack(spacing: 8) {
                    Text(slow.headline).font(.system(size: 28, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                    if let detail = slow.detail { Text(detail).font(.system(size: 15)).foregroundStyle(.secondary) }
                }.multilineTextAlignment(.center)
                SlowGauges(slow: slow)
                if !slow.chosen.isEmpty || slow.step == .quitting { SlowPick(slow: slow) { chooser } }
                else { Text("No leftovers right now, so there’s nothing to quit for you.").foregroundStyle(.secondary).multilineTextAlignment(.center) }
                if !slow.list.isEmpty { Button(slow.seeAll) { slow.showsList = true }.buttonStyle(.link).font(.system(size: 13)) }
                VStack(spacing: 5) {
                    Label(slow.opening, systemImage: "lock.fill")
                    ForEach(slow.diagnosis.upkeep, id: \.self) { Label($0, systemImage: "apple.logo") }
                }.font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }.frame(maxWidth: 620).padding(32).frame(maxWidth: .infinity, minHeight: room.size.height)
        }.scrollBounceBehavior(.basedOnSize) }
    }

    // MARK: The list

    private var review: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                SlowResult(slow: slow)
                HStack(alignment: .center, spacing: 14) {
                    Button { slow.showsList = false } label: { Image(systemName: "chevron.up").font(.system(size: 12, weight: .semibold)).frame(width: 26, height: 26).background(Theme.well, in: .circle).contentShape(.circle) }.buttonStyle(.plain).help("Back to the summary").accessibilityLabel("Back to the summary")
                    VStack(alignment: .leading, spacing: 2) { Text(slow.headline).font(.system(size: 20, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8); Text(slow.opening).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2) }
                    Spacer(minLength: 8)
                    chooser
                    SlowButton(slow: slow)
                }
                if let by = slow.answer?.by { HStack(spacing: 8) { MadeBy(by, "Reviewed"); Text("What’s in use is still decided on this Mac.").font(.system(size: 12)).foregroundStyle(.secondary) } }
                if let problem = slow.problem { Text(problem).font(.system(size: 12)).foregroundStyle(Theme.alert) }
            }.padding(.horizontal, 24).padding(.vertical, 14)
            Divider()
            List {
                section(.leftover, "Leftovers", "Nobody seems to need these any more, so they’re ticked.")
                section(.idle, "Open, but quiet", "Tick what you don’t need. An app with unsaved work asks first.")
                section(.onPurpose, "Running on purpose", "These wait, sync or serve something. Each one is asked about by itself.")
                section(.inUse, "In use", "Protected. \(AppInfo.name) doesn’t offer to quit these.")
                if !slow.diagnosis.upkeep.isEmpty {
                    Section { ForEach(slow.diagnosis.upkeep, id: \.self) { Text($0).foregroundStyle(.secondary).padding(.vertical, 4) } } header: { header("macOS is busy too", "Part of the Mac, so it’s left alone.") }
                }
            }.listStyle(.inset).scrollContentBackground(.hidden)
        }
    }
    @ViewBuilder private func section(_ group: Running.Group, _ title: String, _ note: String) -> some View {
        let these = slow.list.filter { $0.group == group }
        if !these.isEmpty { Section { ForEach(these) { row($0) } } header: { header(title, note) } }
    }
    private func header(_ title: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 1) { Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.primary); Text(note).font(.system(size: 12)).foregroundStyle(.secondary) }.padding(.vertical, 5)
    }
    private func row(_ one: Running) -> some View {
        let going = slow.isChosen(one)
        return HStack(spacing: 14) {
            Group {
                switch one.group {
                case .leftover, .idle: Tick(name: "Quit \(one.name)", state: going ? .on : .off) { slow.choose(one, !going) }
                case .onPurpose: Image(systemName: "clock").foregroundStyle(.tertiary).accessibilityHidden(true)
                case .inUse: Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(.tertiary).accessibilityLabel("Protected")
                }
            }.frame(width: 18)
            ProgramIcon(one: one, size: 32)
            VStack(alignment: .leading, spacing: 2) { Text(one.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle); Text(one.about).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                .frame(maxWidth: .infinity, alignment: .leading).help(one.isApp ? one.name : one.command)
            HStack(spacing: 10) {
                Text(one.reason).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading).help(one.reason)
                if one.group == .onPurpose { Button("Quit…") { asking = one }.controlSize(.small).accessibilityLabel("Quit \(one.name)…") }
            }.frame(width: 280)
            VStack(alignment: .trailing, spacing: 1) {
                Text(one.memory.bytes).font(.system(size: 14, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(going ? .primary : .secondary)
                if let cores = slow.processor(one), cores >= 0.1 { Text("\(Int(cores * 100))% of a core").font(.system(size: 11)).monospacedDigit().foregroundStyle(cores >= 0.7 ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary)) }
                if let part = slow.graphics(one), part >= 0.1 { Text("~\(Int(part * 100))% graphics").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).help("An estimate") }
            }.frame(width: 96, alignment: .trailing)
        }.padding(.vertical, 5).disabled(slow.step == .quitting)
    }

    @ObservedObject private var ai = AIModel.shared
    @ViewBuilder private var chooser: some View {
        if let name = slow.asking { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("\(name) is reading the list").foregroundStyle(.secondary); Button("Stop") { slow.stopAsking() } } }
        else if let provider = ai.provider {
            Button { slow.showsList = true; slow.explain(with: provider) } label: { AILabel(slow.answer == nil ? "Let \(provider.name) Explain" : "Explain Again", provider) }.controlSize(.extraLarge)
                .help("Sends the names, commands, project names and load of up to \(SlowAI.limit) programs to \(provider.name). Passwords and keys are taken out first, and programs in use aren’t sent.")
        } else { ConnectAI(title: "Let AI Explain…", use: .slow, sparkle: true).controlSize(.extraLarge) }
    }
}

extension SlowModel {
    var headline: String {
        let who = diagnosis.culprit.map { "“\($0)”" }
        return switch diagnosis.problem {
        case .memory: load.pressure == .critical ? "Your Mac is out of memory" : "Memory is running low"
        case .processor: who.map { "\($0) is keeping the processor busy" } ?? (diagnosis.upkeep.isEmpty ? "The processor is busy" : "macOS is busy with work of its own")
        case .graphics: who.map { "\($0) seems to keep the graphics busy" } ?? "The graphics are busy"
        case nil: diagnosis.isSettling ? "Nothing stands out so far" : "Nothing is slowing your Mac down"
        }
    }
    var detail: String? {
        switch diagnosis.problem {
        case .memory: diagnosis.culprit.map { "“\($0)” is using the most." }
        case .processor: "It has been like this for a while, not just a moment."
        case .graphics: "macOS doesn’t say this exactly, so it’s an estimate."
        case nil: diagnosis.isSettling ? "Loads that last show up after a minute and a half of watching." : nil
        }
    }
    var seeAll: String { list.count == 1 ? "See 1 Program" : "See All \(list.count) Programs" }
    /// What would go: “4 leftovers”, “2 leftovers and 1 quiet program”.
    var going: String {
        let left = chosen.filter { $0.group == .leftover }.count, open = chosen.count - left
        return [left > 0 ? left.of("leftover") : nil, open > 0 ? open.of("quiet program") : nil].compactMap { $0 }.joined(separator: " and ")
    }
    var goingSize: Int64 { chosen.reduce(0) { $0 + $1.memory } }
    /// What the button does, without saying how much comes back.
    var promise: String { "Quits \(going) using \(goingSize.bytes). macOS decides how much of that comes back." }
}

extension Running {
    /// The small line under a name: the project, and how many programs are behind it.
    var about: String {
        let more = members.count - 1
        return [project.map { "in \($0)" }, ports.first.map { "port \($0)" }, more > 0 ? "with \(more.of("helper"))" : nil].compactMap { $0 }.joined(separator: ", ").capitalizedFirst.nonEmpty ?? (isApp ? "App" : app.map { "From \($0.deletingPathExtension().lastPathComponent)" } ?? "Background program")
    }
}
private extension String { var nonEmpty: String? { isEmpty ? nil : self } }

/// An app's own icon, or a terminal for programs that don't have one.
struct ProgramIcon: View {
    let one: Running
    var size = 32.0
    var body: some View {
        if let app = one.app { Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: size, height: size).accessibilityHidden(true) }
        else {
            RoundedRectangle(cornerRadius: size * 0.235, style: .continuous).fill(Theme.pair(0x3B4048, 0x4A505A).gradient).overlay { Image(systemName: "terminal").font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(.white) }
                .frame(width: size * 0.86, height: size * 0.86).frame(width: size, height: size).accessibilityHidden(true)
        }
    }
}

/// The part a list of processes can't give: what nobody needs any more, and one button.
struct SlowPick<Chooser: View>: View {
    @ObservedObject var slow: SlowModel
    @ViewBuilder var chooser: Chooser
    var body: some View {
        let going = slow.chosen, shown = going.prefix(4)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(slow.going) you can quit").font(.system(size: 16, weight: .semibold))
                    if let by = slow.answer?.by, let finding = slow.finding { HStack(alignment: .firstTextBaseline, spacing: 6) { ProviderMark(name: by, size: 13); Text(finding).fixedSize(horizontal: false, vertical: true) }.foregroundStyle(.secondary).accessibilityElement(children: .ignore).accessibilityLabel("\(by) says: \(finding)") }
                    else { Text(going.contains { $0.group == .idle } ? "What nobody seems to need, and what you ticked." : "Nobody seems to need \(going.count == 1 ? "it" : "them") any more.").foregroundStyle(.secondary) }
                }
                Spacer(minLength: 12)
                Text(slow.goingSize.bytes).font(.system(size: 22, weight: .bold, design: .rounded)).monospacedDigit().accessibilityLabel("Using \(slow.goingSize.bytes)")
            }
            VStack(spacing: 10) {
                ForEach(shown) { one in
                    HStack(spacing: 10) {
                        ProgramIcon(one: one, size: 26)
                        VStack(alignment: .leading, spacing: 0) { Text(one.name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle); Text(one.reason).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1) }
                        Spacer(minLength: 8)
                        Text(one.memory.bytes).font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
                    }.help(one.reason).accessibilityElement(children: .combine)
                }
                if going.count > shown.count { Text("and \(going.count - shown.count) more").font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 36) }
            }
            Divider()
            HStack(spacing: 10) { if let by = slow.answer?.by, slow.finding == nil { MadeBy(by, "Reviewed") }; Spacer(minLength: 8); if slow.answer == nil { chooser }; SlowButton(slow: slow) }.controlSize(.large)
        }.padding(18).card()
    }
}

struct SlowButton: View {
    @ObservedObject var slow: SlowModel
    var body: some View {
        if slow.step == .quitting { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Quitting").foregroundStyle(.secondary) }.frame(height: 36) }
        else { Button { slow.freeUp() } label: { Text("Free Up").padding(.horizontal, 20) }.buttonStyle(.borderedProminent).controlSize(.extraLarge).disabled(slow.chosen.isEmpty).help(slow.promise) }
    }
}

/// Memory, processor and graphics side by side. The one that's the problem stands out.
struct SlowGauges: View {
    @ObservedObject var slow: SlowModel
    var body: some View {
        let d = slow.diagnosis
        HStack(spacing: 14) {
            gauge("Memory", "memorychip", slow.load.pressure.word, 1 - slow.load.available, "\(Int(slow.load.available * 100))% still available", d.problem == .memory)
            gauge("Processor", "cpu", d.processor.map(percent) ?? "–", d.processor, d.isSettling ? "Still watching" : "Over the last two minutes", d.problem == .processor)
            gauge("Graphics", "display", d.graphics.map { "~" + percent($0) } ?? "–", d.graphics, d.graphics == nil ? "This Mac doesn’t say" : "An estimate", d.problem == .graphics)
        }
    }
    private func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
    private func gauge(_ title: String, _ symbol: String, _ value: String, _ part: Double?, _ note: String, _ isProblem: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
            ProgressView(value: min(1, max(0, part ?? 0))).progressViewStyle(Bar(color: isProblem ? .orange : Theme.color(.mac)))
            Text(note).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).card().overlay { RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(isProblem ? .orange : .clear, lineWidth: 2) }
            .accessibilityElement(children: .ignore).accessibilityLabel("\(title), \(value). \(note)\(isProblem ? ". This is the problem" : "")")
    }
}
extension MacLoad.Pressure { var word: String { switch self { case .normal: "Fine"; case .high: "Low"; case .critical: "Very low" } } }

/// What was quit, and memory before and after.
struct SlowResult: View {
    @ObservedObject var slow: SlowModel
    var small = false
    var body: some View {
        if case .done(let outcome, let before, let after) = slow.step {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    Image(systemName: outcome.quit.isEmpty ? "exclamationmark.circle.fill" : "checkmark.circle.fill").font(.system(size: small ? 20 : 28)).foregroundStyle(outcome.quit.isEmpty ? .orange : .green).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(outcome.quit.isEmpty ? "Nothing was quit" : outcome.quit.count == 1 ? "Quit “\(outcome.quit[0])”" : "Quit \(outcome.quit.count.of("program"))").font(Theme.Text.heading).lineLimit(1)
                        if !outcome.forced.isEmpty { Text("\(outcome.forced.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))) had stopped answering, so \(outcome.forced.count == 1 ? "it was" : "they were") forced.").font(.system(size: 12)).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 0)
                    if !small { side("Before", before); Image(systemName: "arrow.right").foregroundStyle(.tertiary).accessibilityHidden(true); side("After", after) }
                    Button { slow.step = .idle } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 22, height: 22).contentShape(.rect) }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Close")
                }
                if small { Text("Memory available: \(part(before)) before, \(part(after)) after.").font(.system(size: 12)).foregroundStyle(.secondary) }
                ForEach(outcome.left.prefix(4), id: \.name) { Text("“\($0.name)” is still running. \($0.why)").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }.padding(small ? 12 : 16).card()
        }
    }
    private func part(_ load: MacLoad) -> String { "\(Int(load.available * 100))%" }
    private func side(_ title: String, _ load: MacLoad) -> some View {
        VStack(alignment: .leading, spacing: 0) { Text(title).font(.system(size: 11)).foregroundStyle(.secondary); Text(load.pressure.word).font(.system(size: 15, weight: .semibold)); Text("\(part(load)) available").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary) }.accessibilityElement(children: .combine)
    }
}

/// In the menu bar panel, only while memory is tight or just after.
struct SlowCard: View {
    @ObservedObject var slow = SlowModel.shared
    let review: () -> Void
    var body: some View {
        if case .done = slow.step { SlowResult(slow: slow, small: true) }
        else if slow.load.pressure >= .high, slow.isReady {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    ToolIcon(id: "slow-mac", category: .mac, size: 32)
                    VStack(alignment: .leading, spacing: 1) { Text(slow.load.pressure == .critical ? "Your Mac is out of memory" : "Memory is running low").font(.system(size: 13, weight: .semibold)); Text(slow.chosen.isEmpty ? "No leftovers to quit right now." : "\(slow.going) you can quit, using \(slow.goingSize.bytes)").font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                if let by = slow.answer?.by, !slow.chosen.isEmpty { MadeBy(by, "Reviewed") }
                HStack(spacing: 12) {
                    if slow.step == .quitting { ProgressView().controlSize(.small); Text("Quitting").foregroundStyle(.secondary) }
                    else if !slow.chosen.isEmpty { Button("Free Up") { slow.freeUp() }.buttonStyle(.borderedProminent) }
                    Button(slow.seeAll, action: review).buttonStyle(.link)
                }
            }.padding(12).frame(maxWidth: .infinity, alignment: .leading).card()
        }
    }
}
