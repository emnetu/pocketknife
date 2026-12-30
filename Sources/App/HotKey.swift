import Carbon.HIToolbox
import Foundation

enum Shortcut: String, CaseIterable {
    case optionCommandK, optionSpace, controlOptionSpace, none
    var title: String {
        switch self { case .optionCommandK: "⌥⌘K"; case .optionSpace: "⌥Space"; case .controlOptionSpace: "⌃⌥Space"; case .none: "None" }
    }
    var code: (key: Int, modifiers: Int)? {
        switch self {
        case .optionCommandK: (kVK_ANSI_K, optionKey | cmdKey)
        case .optionSpace: (kVK_Space, optionKey)
        case .controlOptionSpace: (kVK_Space, controlKey | optionKey)
        case .none: nil
        }
    }
}

/// One global shortcut. This kind needs no Accessibility permission and can't see any other key.
@MainActor final class HotKey {
    static let shared = HotKey()
    var action: () -> Void = {}
    private var key: EventHotKeyRef?
    private var installed = false

    func register(_ shortcut: Shortcut) {
        if let key { UnregisterEventHotKey(key) }
        key = nil
        if !installed {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in MainActor.assumeIsolated { HotKey.shared.action() }; return noErr }, 1, &spec, nil, nil)
            installed = true
        }
        guard let code = shortcut.code else { return }
        RegisterEventHotKey(UInt32(code.key), UInt32(code.modifiers), EventHotKeyID(signature: 0x504B_4E46, id: 1), GetApplicationEventTarget(), 0, &key)
    }
}
