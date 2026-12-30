import AppKit
import CoreGraphics
import Foundation

/// Settings macOS has but doesn't show. Each is one named value, and switching it off puts back what was there.
public struct HiddenSetting: Identifiable, Sendable {
    public enum Value: Equatable, Sendable {
        case flag(Bool), number(Double), text(String)
        var stored: CFPropertyList { switch self { case .flag(let b): b as CFBoolean; case .number(let n): n as CFNumber; case .text(let s): s as CFString } }
        func matches(_ other: Any?) -> Bool {
            switch self {
            case .flag(let b): (other as? NSNumber)?.boolValue == b
            case .number(let n): (other as? NSNumber)?.doubleValue == n
            case .text(let s): other as? String == s
            }
        }
    }
    public let id: String, title: String, group: String
    let domain: String, key: String, on: Value
    /// The program that has to start again before it shows.
    public let restarts: String?

    private static let everywhere = kCFPreferencesAnyApplication as String
    public static let all: [HiddenSetting] = [
        .init(id: "hidden-files", title: "Show hidden files", group: "Finder", domain: "com.apple.finder", key: "AppleShowAllFiles", on: .flag(true), restarts: "Finder"),
        .init(id: "extensions", title: "Show every file's extension", group: "Finder", domain: everywhere, key: "AppleShowAllExtensions", on: .flag(true), restarts: "Finder"),
        .init(id: "path-bar", title: "Show the path bar", group: "Finder", domain: "com.apple.finder", key: "ShowPathbar", on: .flag(true), restarts: "Finder"),
        .init(id: "full-path", title: "Show the full path in the title", group: "Finder", domain: "com.apple.finder", key: "_FXShowPosixPathInTitle", on: .flag(true), restarts: "Finder"),
        .init(id: "folders-first", title: "Keep folders on top when sorting by name", group: "Finder", domain: "com.apple.finder", key: "_FXSortFoldersFirst", on: .flag(true), restarts: "Finder"),
        .init(id: "no-ds-store", title: "Don't leave .DS_Store files on network drives", group: "Finder", domain: "com.apple.desktopservices", key: "DSDontWriteNetworkStores", on: .flag(true), restarts: nil),
        .init(id: "shot-shadow", title: "Window screenshots without a shadow", group: "Screenshots", domain: "com.apple.screencapture", key: "disable-shadow", on: .flag(true), restarts: nil),
        .init(id: "shot-jpeg", title: "Save screenshots as JPEG", group: "Screenshots", domain: "com.apple.screencapture", key: "type", on: .text("jpg"), restarts: nil),
        .init(id: "shot-thumbnail", title: "Save at once, without the floating preview", group: "Screenshots", domain: "com.apple.screencapture", key: "show-thumbnail", on: .flag(false), restarts: nil),
        .init(id: "dock-delay", title: "Show a hidden Dock without waiting", group: "Dock", domain: "com.apple.dock", key: "autohide-delay", on: .number(0), restarts: "Dock"),
        .init(id: "dock-dim", title: "Dim apps you've hidden", group: "Dock", domain: "com.apple.dock", key: "showhidden", on: .flag(true), restarts: "Dock"),
        .init(id: "dock-open", title: "Show only open apps", group: "Dock", domain: "com.apple.dock", key: "static-only", on: .flag(true), restarts: "Dock"),
        .init(id: "key-repeat", title: "Repeat a held key instead of offering accents", group: "Typing and saving", domain: everywhere, key: "ApplePressAndHoldEnabled", on: .flag(false), restarts: nil),
        .init(id: "big-save", title: "Open the save window at full size", group: "Typing and saving", domain: everywhere, key: "NSNavPanelExpandedStateForSaveMode", on: .flag(true), restarts: nil),
        .init(id: "save-here", title: "Save new documents on this Mac, not iCloud", group: "Typing and saving", domain: everywhere, key: "NSDocumentSaveNewDocumentsToCloud", on: .flag(false), restarts: nil),
        .init(id: "straight-mouse", title: "Move the pointer exactly as far as the mouse", group: "Mouse", domain: everywhere, key: "com.apple.mouse.linear", on: .flag(true), restarts: nil),
    ]

    /// Tests hand in a domain of their own.
    private func place(_ test: String?) -> CFString { (test ?? domain) as CFString }
    public func isOn(in test: String? = nil) -> Bool { on.matches(CFPreferencesCopyValue(key as CFString, place(test), kCFPreferencesCurrentUser, kCFPreferencesAnyHost)) }
    public func set(_ wanted: Bool, in test: String? = nil, memory: UserDefaults = Kept.store) throws {
        guard wanted != isOn(in: test) else { return }
        let old = "hidden.before.\(id)", place = place(test)
        let value: CFPropertyList?
        if wanted {
            // Whatever was there comes back when this is switched off. Usually that's nothing.
            memory.set(CFPreferencesCopyValue(key as CFString, place, kCFPreferencesCurrentUser, kCFPreferencesAnyHost), forKey: old)
            value = on.stored
        } else { value = memory.object(forKey: old) as CFPropertyList?; memory.removeObject(forKey: old) }
        CFPreferencesSetValue(key as CFString, value, place, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard CFPreferencesSynchronize(place, kCFPreferencesCurrentUser, kCFPreferencesAnyHost), isOn(in: test) == wanted else { throw Problem("macOS wouldn't change “\(title)”.") }
    }
    /// Only ever Finder or the Dock, which macOS starts again by itself.
    public static func restart(_ name: String) async throws {
        guard ["Finder", "Dock"].contains(name) else { return }
        _ = try? await System.output("/usr/bin/killall", [name])
    }
}

public enum Displays {
    public struct Mode: Identifiable, Hashable, Sendable {
        public let number: Int32, width: Int, height: Int, pixels: Int, rate: Double
        public var isSharp: Bool { pixels > width }
        public var id: Int32 { number }
        public var name: String { "\(width) × \(height)" + (rate > 0 ? ", \(Int(rate.rounded())) Hz" : "") + (isSharp ? "" : ", not sharp") }
    }
    public struct Display: Identifiable, Sendable { public let id: CGDirectDisplayID, name: String, modes: [Mode], current: Int32 }

    @MainActor public static func all() -> [Display] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map { id in
            let screen = NSScreen.screens.first { ($0.deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value == id }
            let now = CGDisplayCopyDisplayMode(id)
            var best: [String: Mode] = [:]
            for m in modes(id) {
                let mode = Mode(number: m.ioDisplayModeID, width: m.width, height: m.height, pixels: m.pixelWidth, rate: m.refreshRate), key = "\(m.width)x\(m.height)@\(Int(m.refreshRate.rounded()))"
                if best[key].map({ $0.pixels < mode.pixels }) ?? true || m.ioDisplayModeID == now?.ioDisplayModeID { best[key] = mode }
            }
            return Display(id: id, name: screen?.localizedName ?? (CGDisplayIsBuiltin(id) != 0 ? "Built-in display" : "Display \(id)"), modes: best.values.sorted { ($0.width, $0.height, $0.rate) > ($1.width, $1.height, $1.rate) }, current: now?.ioDisplayModeID ?? 0)
        }
    }
    private static func modes(_ id: CGDirectDisplayID) -> [CGDisplayMode] {
        ((CGDisplayCopyAllDisplayModes(id, [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary) as? [CGDisplayMode]) ?? []).filter { $0.isUsableForDesktopGUI() }
    }
    /// Lasts until logging out, so a bad choice can't outlive a restart.
    public static func set(_ mode: Int32, on display: CGDirectDisplayID) throws {
        guard let wanted = modes(display).first(where: { $0.ioDisplayModeID == mode }) else { throw Problem("This display doesn't offer that size any more.") }
        var setup: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&setup) == .success, CGConfigureDisplayWithDisplayMode(setup, display, wanted, nil) == .success, CGCompleteDisplayConfiguration(setup, .forSession) == .success else { throw Problem("The display wouldn't switch to that size.") }
    }
}

/// Changes or swallows input as it passes. Needs Accessibility permission, which only the person can give.
@MainActor public final class InputTap {
    public enum Job: Sendable { case reverseWheel, muteKeys }
    private let job: Job
    private var port: CFMachPort?, source: CFRunLoopSource?
    public init(_ job: Job) { self.job = job }
    public var isOn: Bool { port != nil }
    public static var isAllowed: Bool { AXIsProcessTrusted() }
    /// Shows macOS's own request.
    public static func ask() { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }

    public func start() -> Bool {
        guard port == nil else { return true }
        // 14 is what the volume, brightness and media keys send.
        let kinds: [CGEventType] = job == .reverseWheel ? [.scrollWheel] : [.keyDown, .keyUp, .flagsChanged, CGEventType(rawValue: 14)!]
        let mask = kinds.reduce(CGEventMask(0)) { $0 | 1 << $1.rawValue }
        let handler: CGEventTapCallBack = { _, type, event, box in
            guard let box else { return Unmanaged.passUnretained(event) }
            let tap = Unmanaged<InputTap>.fromOpaque(box).takeUnretainedValue()
            return MainActor.assumeIsolated {
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { if let port = tap.port { CGEvent.tapEnable(tap: port, enable: true) }; return Unmanaged.passUnretained(event) }
                switch tap.job {
                case .muteKeys: return nil
                case .reverseWheel: InputTap.reverse(event); return Unmanaged.passUnretained(event)
                }
            }
        }
        guard let made = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: handler, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        port = made; source = CFMachPortCreateRunLoopSource(nil, made, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        return true
    }
    public func stop() {
        if let port { CGEvent.tapEnable(tap: port, enable: false); CFMachPortInvalidate(port) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        port = nil; source = nil
    }
    /// Turns a mouse wheel around. Trackpads scroll smoothly and are left alone.
    nonisolated static func reverse(_ event: CGEvent) {
        guard event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0 else { return }
        let lines = event.getIntegerValueField(.scrollWheelEventDeltaAxis1), points = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1), exact = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        // Setting the lines also rewrites the other two, so it goes first.
        event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: -lines)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: -exact)
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: -points)
    }
}

/// Remembers what was copied while it's switched on. Kept in memory only, and gone when the app quits.
@MainActor public final class ClipboardHistory: ObservableObject {
    public struct Item: Identifiable, Equatable {
        public enum Content: Equatable { case text(String), picture(Data), files([URL]) }
        public let id = UUID()
        public let content: Content, at: Date
        public static func == (a: Item, b: Item) -> Bool { a.id == b.id }
    }
    @Published public private(set) var items: [Item] = []
    @Published public private(set) var isOn = false
    private let board: NSPasteboard
    private var seen = 0, timer: Timer?
    private static let most = 100, private_ = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword"]
    public init(board: NSPasteboard = .general) { self.board = board }

    public func start() {
        guard !isOn else { return }
        isOn = true; seen = board.changeCount
        timer = .scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
    }
    public func stop() { timer?.invalidate(); timer = nil; isOn = false }
    public func clear() { items = [] }
    public func remove(_ item: Item) { items.removeAll { $0.id == item.id } }

    func look() {
        guard board.changeCount != seen else { return }
        seen = board.changeCount
        let types = board.types ?? []
        // Password managers mark what they copy. Those are never kept.
        guard !types.contains(where: { Self.private_.contains($0.rawValue) }) else { return }
        let content: Item.Content
        if let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !files.isEmpty { content = .files(files) }
        else if let text = board.string(forType: .string), !text.isEmpty { guard text.utf8.count < 2_000_000 else { return }; content = .text(text) }
        else if let picture = board.data(forType: .png) ?? board.data(forType: .tiff), picture.count < 30_000_000 { content = .picture(picture) }
        else { return }
        items.removeAll { $0.content == content }
        items.insert(Item(content: content, at: .now), at: 0)
        if items.count > Self.most { items.removeLast(items.count - Self.most) }
    }
    public func copy(_ item: Item) {
        board.clearContents()
        switch item.content {
        case .text(let text): board.setString(text, forType: .string)
        case .files(let files): board.writeObjects(files as [NSURL])
        case .picture(let data): board.setData(data, forType: data.starts(with: [0x89, 0x50]) ? .png : .tiff)
        }
        seen = board.changeCount
        items.removeAll { $0.id == item.id }; items.insert(Item(content: item.content, at: .now), at: 0)
    }
}
