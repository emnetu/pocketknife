import AppKit
import Core
import Registry
import SwiftUI

/// Rules: a sentence, the card it becomes, and the rules that are on.
struct RulesView: View {
    let tool: Tool
    @ObservedObject var rules = RulesModel.shared
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Group {
            if let draft = rules.draft { RuleCard(rules: rules, draft: draft) }
            else if rules.state.rules.isEmpty && rules.state.questions.isEmpty && rules.deeds.isEmpty && rules.state.trouble == nil { welcome }
            else { list }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).paper(Theme.color(tool.category))
        .task { model.attached = []; await rules.refresh() }
    }

    private var welcome: some View {
        Welcome(title: "Say it once", note: "Type what should happen to new files. You see the rule and what it would do before it’s on.") { ToolScene(tool: tool) } controls: { VStack(spacing: 18) { SentenceBox(rules: rules, examples: true); NamingSwitch(rules: rules).padding(12).card() }.frame(maxWidth: 520) }
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                SentenceBox(rules: rules)
                if let trouble = rules.state.trouble { Label(trouble, systemImage: "exclamationmark.triangle").font(Theme.Text.body).fixedSize(horizontal: false, vertical: true) }
                if !rules.state.questions.isEmpty { section("Where do these belong?") { ForEach(rules.state.questions) { QuestionRow(rules: rules, question: $0).padding(12).card() } } }
                if rules.naming == nil { NamingSwitch(rules: rules).padding(12).card() }
                if !rules.state.rules.isEmpty { section("Your rules") { ForEach(rules.state.rules) { RuleRow(rules: rules, rule: $0) } } }
                if !rules.deeds.isEmpty { section("What they did") { VStack(spacing: 0) { ForEach(rules.deeds) { DeedRow(rules: rules, deed: $0).padding(.vertical, 7); if $0.id != rules.deeds.last?.id { Divider() } } }.padding(.horizontal, 12).padding(.vertical, 4).card() } }
            }.padding(20).frame(maxWidth: 760).frame(maxWidth: .infinity)
        }
    }
    private func section(_ title: String, @ViewBuilder _ content: () -> some View) -> some View { VStack(alignment: .leading, spacing: Theme.Space.s) { Text(title).font(Theme.Text.heading); content() } }
}

/// Where a rule begins, with what reading it sends and to whom.
private struct SentenceBox: View {
    @ObservedObject var rules: RulesModel
    var examples = false
    @ObservedObject private var ai = AIModel.shared
    private let some = ["Keep my Downloads tidy", "Convert any HEIC I download to JPG", "Put any repo I clone onto the Desktop into Projects"]
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                TextField("What should happen to new files?", text: $rules.sentence).textFieldStyle(.plain).font(.system(size: 15)).onSubmit { rules.write() }.disabled(rules.reading != nil)
                if rules.reading != nil { ProgressView().controlSize(.small); Button("Stop") { rules.cancel() } }
                else { Button { rules.write() } label: { Text(ai.provider.map { "Make Rule with \($0.name)" } ?? "Make Rule") }.main().disabled(rules.sentence.trimmingCharacters(in: .whitespaces).isEmpty) }
            }.padding(.leading, 14).padding(.trailing, 8).frame(height: 46).background(Theme.field, in: .rect(cornerRadius: 12, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.edge))
            if let note = rules.note { Text(note).font(Theme.Text.body).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true) }
            if let name = ai.provider?.name {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    ProviderMark(name: name, size: 13)
                    Text("\(name) gets your sentence and folder names, never what’s in your files.").font(Theme.Text.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: examples ? 440 : .infinity, alignment: .leading)
            }
            if examples {
                VStack(spacing: 6) { ForEach(some, id: \.self) { text in Button(text) { rules.sentence = text; rules.write() }.buttonStyle(.link) } }.padding(.top, 4).disabled(rules.reading != nil)
                if ai.provider == nil { ConnectAI(title: "Connect AI to Say It Any Way You Like…", use: .rules, sparkle: true) }
            }
        }
    }
}

/// The one rule that can be turned on without a sentence. The same switch is in Settings.
struct NamingSwitch: View {
    @ObservedObject var rules: RulesModel
    var body: some View {
        Toggle(isOn: Binding { rules.naming.map { !$0.isPaused } ?? false } set: { rules.nameDownloads($0) }) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Name downloads by what’s in them")
                Text(rules.namingProblem.map { "This uses Apple’s model on this Mac. \($0)" } ?? "IMG_2041 and document(3) get names that say what they are. The files are read on this Mac.").font(Theme.Text.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.toggleStyle(.switch).disabled(rules.namingProblem != nil && rules.naming == nil)
    }
}

/// One rule that's on, or paused.
private struct RuleRow: View {
    @ObservedObject var rules: RulesModel
    let rule: Rule
    @State private var isRemoving = false
    @ObservedObject private var ai = AIModel.shared
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            RuleIcon(rule: rule, size: 36).opacity(rule.isPaused ? 0.5 : 1)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) { Text(rule.name).font(Theme.Text.strong); if !rule.isFixed, let provider = ai.provider { ProviderMark(name: provider.name, size: 12).help("\(provider.name) decides where each file goes") } }
                Text("\(rule.trigger). \(rule.does).").font(Theme.Text.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let trouble = rule.trouble { Label("Paused itself. \(trouble)", systemImage: "exclamationmark.triangle.fill").font(Theme.Text.body).foregroundStyle(Theme.alert).fixedSize(horizontal: false, vertical: true) }
                else if rule.isPaused { Text("Paused").font(Theme.Text.small).foregroundStyle(.secondary) }
                else if rule.count > 0 { Text("\(rule.count.of("time")) so far").font(Theme.Text.small).foregroundStyle(.secondary) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Toggle("\(rule.name) is on", isOn: Binding { !rule.isPaused } set: { _ in rules.toggle(rule) }).toggleStyle(.switch).controlSize(.small).labelsHidden().help(rule.isPaused ? "Turn on again" : "Pause")
            Button { rules.edit(rule) } label: { Image(systemName: "pencil").frame(width: 24, height: 22) }.buttonStyle(.borderless).help("Edit").accessibilityLabel("Edit \(rule.name)")
            Button { isRemoving = true } label: { Image(systemName: "trash").frame(width: 24, height: 22) }.buttonStyle(.borderless).help("Delete").accessibilityLabel("Delete \(rule.name)")
        }
        .padding(12).card()
        .confirmationDialog("Delete “\(rule.name)”?", isPresented: $isRemoving) { Button("Delete Rule", role: .destructive) { rules.remove(rule) } } message: { Text("It stops watching. Files it already handled stay where they are.") }
    }
}

struct RuleIcon: View {
    let rule: Rule
    var size = 36.0
    var body: some View {
        if case .tool(let id, _, _) = rule.action, let tool = Tools.find(id) { ToolIcon(tool, size: size) }
        else if rule.action == .name, let tool = Tools.find("batch-rename") { ToolIcon(tool, size: size) }
        else { ToolIcon(id: rule.isFixed ? "unzip" : "rules", category: .files, size: size) }
    }
}

extension Rule {
    /// "New HEIC files in Downloads"
    var trigger: String { (things == "everything new" ? "Everything new" : "New \(things)") + " in \(places)" }
}

/// The card someone confirms: where, when, what, and what it would do to what's there now.
private struct RuleCard: View {
    @ObservedObject var rules: RulesModel
    let draft: RulesModel.Draft
    @ObservedObject private var ai = AIModel.shared
    private var rule: Rule { draft.rule }

    var body: some View {
        VStack(spacing: Theme.Space.m) {
            HStack(alignment: .top, spacing: Theme.Space.m) { card.frame(minWidth: 280, maxWidth: 350); preview }
            footer
        }.padding(.horizontal, 16).padding(.bottom, 14).padding(.top, 4)
    }

    private var card: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    RuleIcon(rule: rule, size: 40)
                    TextField("Name", text: Binding { rule.name } set: { name in rules.draft?.rule.name = name }).textFieldStyle(.plain).font(.system(size: 18, weight: .bold)).accessibilityLabel("Name of the rule")
                }
                part("Watches") {
                    Flow(spacing: 6) {
                        ForEach(rule.folders, id: \.path) { folder in
                            HStack(spacing: 5) {
                                Image(systemName: "folder.fill").foregroundStyle(Theme.color(.files)); Text(rules.short(folder)).lineLimit(1).truncationMode(.middle)
                                if rule.folders.count > 1 { Button { rules.change { $0.folders.removeAll { $0.path == folder.path } } } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Stop watching \(folder.lastPathComponent)") }
                            }.font(Theme.Text.body).padding(.horizontal, 9).frame(height: 26).recess(radius: 8).help(folder.path)
                        }
                        Menu("Add Folder") {
                            ForEach(["Desktop", "Downloads"], id: \.self) { name in if !rule.folders.contains(where: { $0.lastPathComponent == name }) { Button(name) { add(rules.home.appendingPathComponent(name, isDirectory: true)) } } }
                            Button("Choose…") { if let url = rules.pick("Watch", from: rules.home) { add(url) } }
                        }.fixedSize().controlSize(.small).frame(height: 26)
                    }
                    Text("Things right inside, not in folders deeper down.").font(Theme.Text.small).foregroundStyle(.secondary)
                }
                part("When") { Text(rule.things == "everything new" ? "Anything new arrives" : "New \(rule.things) arrive").font(Theme.Text.body); Text("It waits until a download has finished.").font(Theme.Text.small).foregroundStyle(.secondary) }
                part("Does") { does }
                part("In your words") {
                    TextField("What should happen?", text: Binding { draft.words } set: { rules.draft?.words = $0 }, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(1...4).onSubmit { rules.write() }
                    if draft.words != rule.words { Button { rules.write() } label: { if let provider = ai.provider { AILabel("Read Again", provider, size: 12) } else { Text("Read Again") } }.disabled(rules.reading != nil).help(ai.provider.map { "Sends the sentence and the names of your folders to \($0.name)" } ?? "") }
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }.scrollBounceBehavior(.basedOnSize).card()
    }

    @ViewBuilder private var does: some View {
        switch rule.action {
        case .move(let to, _):
            Text(rule.does).font(Theme.Text.body)
            HStack(spacing: 8) { Text(rules.short(to)).font(Theme.Text.small).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle); Button("Change…") { if let url = rules.pick("Move Here", from: rules.home) { rules.change { $0.action = .move(to: url, makes: false) } } }.controlSize(.small) }
        case .tool(let id, let settings, let replaces):
            // The box under it says what happens to the original.
            Text(rule.does.components(separatedBy: ", and ")[0]).font(Theme.Text.body)
            Toggle("Put the original in the Trash", isOn: Binding { replaces } set: { on in rules.change { $0.action = .tool(id: id, settings: settings, replaces: on) } }).font(Theme.Text.body)
        case .name:
            Text(rule.does).font(Theme.Text.body).fixedSize(horizontal: false, vertical: true)
            Text("Files are read on this Mac, and what’s in them is never sent. A name that already fits stays.").font(Theme.Text.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        case .sort:
            HStack(spacing: 6) { if let provider = ai.provider { ProviderMark(name: provider.name) }; Text(rule.does).font(Theme.Text.body) }
            Text(ai.provider.map { "\($0.name) gets each new file’s name, folder, size, date and kind, and some of your folder and file names. Never what’s in them. If it isn’t sure, it asks you." }
                ?? "Picks among the folders you have, and asks about the rest.").font(Theme.Text.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func add(_ url: URL) { rules.change { if !$0.folders.contains(where: { $0.path == url.path }) { $0.folders.append(url) } } }
    private func part(_ title: String, @ViewBuilder _ content: () -> some View) -> some View { VStack(alignment: .leading, spacing: 6) { Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary); content() } }

    // MARK: What it would do

    private var preview: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("What’s there now").font(Theme.Text.heading).fixedSize()
                    Spacer(minLength: 4)
                    if case .ready(let seen) = rules.preview, let by = seen.by { MadeBy(by, "Sorted") }
                }
                if case .ready(let seen) = rules.preview, !seen.rows.isEmpty { Text(sum(seen)).font(Theme.Text.small).foregroundStyle(.secondary) }
            }.padding(.horizontal, 16).padding(.vertical, 12)
            Divider()
            switch rules.preview {
            case .none:
                VStack(spacing: 10) {
                    Button { rules.rehearse() } label: { if !rule.isFixed, let provider = ai.provider { AILabel("Preview", provider) } else { Text("Preview") } }
                    if !rule.isFixed, let name = ai.provider?.name { Text("Sends the names, sizes, dates and kinds of up to 40 files in \(rule.places), your folder names and a few file names from each, to \(name).").font(Theme.Text.small).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 280) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            case .looking: VStack(spacing: 10) { ProgressView(); Text(!rule.isFixed ? ai.provider.map { "\($0.name) is looking" } ?? "Looking" : rule.action == .name ? "Reading them on this Mac" : "Looking").foregroundStyle(.secondary) }.frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let why): Message(symbol: "exclamationmark.triangle", title: "No preview", note: why, button: "Try Again") { rules.rehearse() }
            case .ready(let seen):
                if seen.rows.isEmpty { Message(symbol: "tray", title: "Nothing there yet", note: "The rule waits for new files.") }
                else {
                    ScrollView { LazyVStack(spacing: 0) { ForEach(seen.rows) { row in line(row); Divider().padding(.leading, 54) } } }
                    if seen.rows.contains(where: \.acts) {
                        Divider()
                        Toggle("Also do this to the \(seen.rows.filter(\.acts).count.of("file")) there now", isOn: Binding { draft.includes } set: { rules.draft?.includes = $0 }).font(Theme.Text.body).padding(.horizontal, 16).padding(.vertical, 10)
                    }
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).card()
    }
    private func sum(_ seen: Rehearsed) -> String {
        let acts = seen.rows.filter(\.acts).count, asks = seen.rows.filter { if case .asks = $0.outcome { true } else { false } }.count
        return ["\(acts) of \(seen.rows.count) would change", asks > 0 ? "\(asks) to ask about" : nil, seen.more > 0 ? "\(seen.more) more not looked at" : nil].compactMap { $0 }.joined(separator: ", ")
    }
    private func line(_ row: Rehearsed.Row) -> some View {
        let (text, why): (String, String) = switch row.outcome {
        case .moves(let to, let why): (rules.short(to), why)
        case .stays(let why): ("Stays", why)
        case .asks(_, let why): ("Asks you", why)
        case .renames(let name): (name, "")
        case .becomes(let ending): (isConversion ? row.url.deletingPathExtension().lastPathComponent + "." + ending : ending, "")
        }
        return HStack(spacing: 10) {
            FileIcon(url: row.url, size: 28)
            Text(row.url.lastPathComponent).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading).help(row.url.path)
            Image(systemName: "arrow.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary).opacity(row.acts ? 1 : 0).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) { Text(text).foregroundStyle(row.acts ? .primary : .secondary).lineLimit(rule.action == .name ? 3 : 1).truncationMode(.middle).fixedSize(horizontal: false, vertical: true); if !why.isEmpty { Text(why).font(Theme.Text.small).foregroundStyle(.secondary).lineLimit(1).help(why) } }.frame(maxWidth: .infinity, alignment: .leading)
        }.font(Theme.Text.body).padding(.horizontal, 16).padding(.vertical, 7).accessibilityElement(children: .combine)
    }
    private var isConversion: Bool { if case .tool(_, let settings, _) = rule.action { settings["format"] != nil } else { false } }

    private var footer: some View {
        HStack(spacing: 10) {
            if let reading = rules.reading { ProgressView().controlSize(.small); Text("\(reading) is reading it").foregroundStyle(.secondary) }
            else if let note = rules.note { Text(note).font(Theme.Text.body).lineLimit(2).help(note) }
            Spacer()
            Button("Cancel") { rules.cancel() }.keyboardShortcut(.cancelAction)
            Button(draft.isNew ? "Turn On" : "Save") { rules.turnOn() }.main().keyboardShortcut(.defaultAction).disabled(rules.isSaving || rules.reading != nil || rule.folders.isEmpty || rule.name.trimmingCharacters(in: .whitespaces).isEmpty)
        }.controlSize(.large)
    }
}

// MARK: Shared with the menu bar

/// Something a rule wasn't sure about. It's asked once.
struct QuestionRow: View {
    @ObservedObject var rules: RulesModel
    let question: RuleQuestion
    var compact = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                FileIcon(url: question.url, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(compact ? "Where does \(question.name) go?" : question.name).font(Theme.Text.strong).lineLimit(compact ? 2 : 1).truncationMode(.middle)
                    HStack(spacing: 5) { if let by = question.by { ProviderMark(name: by, size: 12).help("\(by) wasn’t sure") }; Text(question.reason.isEmpty && question.by != nil ? "\(question.by!) wasn’t sure." : question.reason).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2) }
                        .accessibilityElement(children: .ignore).accessibilityLabel((question.by.map { "\($0) wasn’t sure. " } ?? "") + question.reason)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            // In the menu bar it stays on one line, with fewer folders if it has to.
            if compact { ViewThatFits(in: .horizontal) { HStack(spacing: 6) { choices(2) }; HStack(spacing: 6) { choices(1) }; Flow(spacing: 6) { choices(1) } }.controlSize(.small) }
            else { Flow(spacing: 6) { choices(3) }.controlSize(.small).padding(.leading, 38) }
        }
    }
    @ViewBuilder private func choices(_ most: Int) -> some View {
        ForEach(question.guesses.prefix(most), id: \.path) { folder in Button(folder.lastPathComponent) { rules.answer(question, folder) }.help("Move to \(rules.short(folder))") }
        Button("Choose…") { rules.choose(for: question) }
        Button("Leave It") { rules.answer(question, nil) }.help("It stays where it is, and isn’t asked about again")
    }
}

/// One thing a rule did, with the way back.
struct DeedRow: View {
    @ObservedObject var rules: RulesModel
    let deed: RuleDeed
    var body: some View {
        HStack(spacing: 10) {
            FileIcon(url: deed.result ?? URL(fileURLWithPath: "/" + deed.name), size: 26).opacity(deed.isUndone ? 0.5 : 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(deed.text).font(.system(size: 12.5)).lineLimit(2).truncationMode(.middle).foregroundStyle(deed.isUndone ? .secondary : .primary)
                HStack(spacing: 5) { if let by = deed.by { ProviderMark(name: by, size: 11).help("\(by) chose the folder") }; Text(deed.date.formatted(.relative(presentation: .named)).capitalizedFirst).font(.system(size: 11)).foregroundStyle(.secondary) }
                    .accessibilityElement(children: .ignore).accessibilityLabel((deed.by.map { "Sorted by \($0). " } ?? "") + deed.date.formatted(.relative(presentation: .named)).capitalizedFirst)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if deed.isUndone { Text("Undone").font(.system(size: 11)).foregroundStyle(.secondary) }
            else {
                if let url = deed.result { Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: { Image(systemName: "folder") }.buttonStyle(.borderless).help("Show in Finder").accessibilityLabel("Show \(url.lastPathComponent) in Finder") }
                Button("Undo") { rules.undo([deed]) }.controlSize(.small).accessibilityLabel("Undo, \(deed.text)")
            }
        }
    }
}

/// Open questions and the last few things rules did, in the menu bar panel.
struct RulesInPanel: View {
    @ObservedObject var rules = RulesModel.shared
    let open: () -> Void
    var body: some View {
        if !rules.state.questions.isEmpty { VStack(alignment: .leading, spacing: 12) { ForEach(rules.state.questions.prefix(2)) { QuestionRow(rules: rules, question: $0, compact: true) }; if rules.state.questions.count > 2 { more("\(rules.state.questions.count - 2) more to ask about") } }.padding(12).card() }
        if let paused = rules.state.rules.first(where: { $0.trouble != nil }) {
            Button(action: open) { Label { VStack(alignment: .leading, spacing: 1) { Text("\(paused.name) paused itself").font(Theme.Text.strong); Text(paused.trouble ?? "").font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(3).multilineTextAlignment(.leading) } } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.alert) }.frame(maxWidth: .infinity, alignment: .leading).padding(12).contentShape(.rect) }.buttonStyle(.plain).card()
        }
        if !rules.deeds.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack { Text("Done by your rules").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary); Spacer(); more("Show All") }
                ForEach(rules.deeds.prefix(4)) { DeedRow(rules: rules, deed: $0) }
            }.padding(.horizontal, 4)
        }
    }
    private func more(_ title: String) -> some View { Button(title, action: open).buttonStyle(.link).font(.system(size: 11)) }
}
