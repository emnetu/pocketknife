import AppKit
import Core
import Registry
import SwiftUI

/// The small notice under the menu bar icon. It never takes the keyboard, needs no permission for notifications, and fades by itself.
@MainActor final class RuleNotice: ObservableObject {
    static let shared = RuleNotice()
    /// Never key, so typing somewhere else goes on.
    private final class Pane: NSPanel { override var canBecomeKey: Bool { false }; override var canBecomeMain: Bool { false } }
    /// One click is enough, though the app isn't in front.
    private final class Host: NSHostingView<NoticeView> { override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }

    @Published private(set) var told: RulesModel.Told?
    private(set) var pane: NSPanel?
    private var fading: Task<Void, Never>?, isHeld = false
    /// Where the icon is on screen, and whether the panel, which lists the same things, is open.
    var anchor: () -> (NSRect, NSScreen)? = { nil }
    var isCovered: () -> Bool = { false }
    /// Checks make this shorter.
    var lasts = 6.0

    func show(_ new: RulesModel.Told) {
        guard !isCovered() else { return }
        // Things that happen while it's up join it, so nothing goes by unseen.
        if case .did(let now) = new, case .did(let before) = told { told = .did(before + now) } else { told = new }
        let pane = pane ?? make(); self.pane = pane
        place(pane)
        if !pane.isVisible { pane.alphaValue = 0; pane.orderFrontRegardless() }
        NSAnimationContext.runAnimationGroup { $0.duration = 0.18; pane.animator().alphaValue = 1 }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: NoticeView.title(told) + NoticeView.credit(told), .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        wait()
    }
    /// It stays while the pointer is on it.
    func hold(_ on: Bool) { isHeld = on; if on { fading?.cancel() } else if told != nil { wait() } }
    func hide() {
        fading?.cancel(); isHeld = false
        guard let pane, told != nil else { return }
        told = nil
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.35; pane.animator().alphaValue = 0 }) { MainActor.assumeIsolated { if self.told == nil { pane.orderOut(nil) } } }
    }

    private func wait() {
        fading?.cancel(); guard !isHeld else { return }
        let time = switch told { case .asks, .trouble, .plan: lasts * 2; case .back: lasts / 2; default: lasts }
        fading = Task { try? await Task.sleep(for: .seconds(time)); if !Task.isCancelled { hide() } }
    }
    private func make() -> NSPanel {
        let pane = Pane(contentRect: .init(x: 0, y: 0, width: NoticeView.width, height: 60), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        pane.isReleasedWhenClosed = false; pane.hidesOnDeactivate = false; pane.level = .statusBar; pane.isOpaque = false; pane.backgroundColor = .clear; pane.hasShadow = true
        pane.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]; pane.title = "\(AppInfo.name) notice"
        pane.contentView = Host(rootView: NoticeView(notice: self))
        return pane
    }
    private func place(_ pane: NSPanel) {
        guard let view = pane.contentView else { return }
        view.layoutSubtreeIfNeeded(); let size = view.fittingSize
        guard let (icon, on) = anchor() ?? NSScreen.main.map({ (NSRect(x: $0.visibleFrame.maxX - 40, y: $0.visibleFrame.maxY, width: 0, height: 0), $0) }) else { return }
        let room = on.visibleFrame, x = min(max(icon.midX - size.width / 2, room.minX + 8), room.maxX - size.width - 8)
        pane.setFrame(.init(x: x, y: min(icon.minY, room.maxY) - 6 - size.height, width: size.width, height: size.height), display: true)
    }
}

struct NoticeView: View {
    static let width = 340.0
    @ObservedObject var notice: RuleNotice
    @ObservedObject private var rules = RulesModel.shared

    var body: some View {
        Group {
            switch notice.told {
            case .did(let deeds): row(icon: deeds.last.map { AnyView(FileIcon(url: $0.result ?? URL(fileURLWithPath: "/" + $0.name), size: 28)) }, Self.title(notice.told), nil, deeds: deeds) { Button(deeds.count == 1 ? "Undo" : "Undo All") { notice.hide(); rules.undo(deeds) } }
            case .asks(let question): QuestionRow(rules: rules, question: question, compact: true)
            case .trouble(let title, let why): row(icon: AnyView(symbol("exclamationmark.triangle.fill", Theme.alert)), title, why) { Button("Rules") { notice.hide(); AppModel.shared.showTool(Tools.find("rules")) } }
            case .plan(let review): row(icon: AnyView(symbol("trash", .secondary)), Self.title(notice.told), "Nothing moves until you say so.") { Button("Review…") { notice.hide(); AppModel.shared.showTool(nil); PlansModel.shared.review(review) } }
            case .back(let text): row(icon: AnyView(symbol("arrow.uturn.backward.circle.fill", .secondary)), text, nil) { EmptyView() }
            case nil: Color.clear.frame(height: 36)
            }
        }
        .padding(12).frame(width: Self.width)
        .background(Theme.page.opacity(0.6)).background(PanelGlass()).clipShape(.rect(cornerRadius: 16, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.edge, lineWidth: 0.5))
        .fixedSize().onHover { notice.hold($0) }
        // Answered here or in the panel, a question has nothing left to say.
        .onChange(of: rules.state.questions.map(\.id)) { _, open in if case .asks(let question) = notice.told, !open.contains(question.id) { notice.hide() } }
    }
    private func symbol(_ name: String, _ color: Color) -> some View { Image(systemName: name).font(.system(size: 20)).foregroundStyle(color).frame(width: 28) }
    private func row(icon: AnyView?, _ title: String, _ note: String?, deeds: [RuleDeed] = [], @ViewBuilder _ button: () -> some View) -> some View {
        HStack(spacing: 10) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                // One that a provider sorted says so. Fixed rules have nothing to add.
                if deeds.count == 1, let by = deeds[0].by { MadeBy(by, "Sorted", size: 11.5) }
                else if deeds.count > 1 { ForEach(deeds.suffix(3)) { deed in HStack(spacing: 5) { if let by = deed.by { ProviderMark(name: by, size: 11) }; Text(deed.text).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }.accessibilityElement(children: .ignore).accessibilityLabel(deed.text + (deed.by.map { ", sorted by \($0)" } ?? "")) } }
                if let note, !note.isEmpty { Text(note).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(4).fixedSize(horizontal: false, vertical: true) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            button().controlSize(.small)
        }
    }
    /// Who decided, for VoiceOver.
    static func credit(_ told: RulesModel.Told?) -> String {
        let by = switch told { case .did(let deeds): Set(deeds.compactMap(\.by)).sorted().first; case .asks(let question): question.by; default: String?.none }
        return by.map { if case .asks = told { ". \($0) wasn’t sure" } else { ". Sorted by \($0)" } } ?? ""
    }
    static func title(_ told: RulesModel.Told?) -> String {
        switch told {
        case .did(let deeds): deeds.count == 1 ? deeds[0].text : "\(deeds.count.of("change")) by your rules"
        case .asks(let question): "Where does \(question.name) go?"
        case .trouble(let title, let why): "\(title). \(why)"
        case .back(let text): text
        case .plan(let review): review.title
        case nil: ""
        }
    }
}
