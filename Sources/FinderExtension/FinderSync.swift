import Cocoa
import FinderSync
import Registry

@objc(FinderSync)
final class FinderSync: FIFinderSync {
    override init() {
        super.init()
        FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/")]
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        guard menuKind == .contextualMenuForItems else { return nil }
        let menu = NSMenu(title: "")
        let item = NSMenuItem(title: "Convert to", action: nil, keyEquivalent: "")
        let sub = NSMenu(title: "")
        sub.addItem(NSMenuItem(title: "JPEG", action: #selector(run(_:)), keyEquivalent: ""))
        item.submenu = sub
        menu.addItem(item)
        return menu
    }

    @objc func run(_ sender: NSMenuItem) {
        let urls = FIFinderSyncController.default().selectedItemURLs() ?? []
        if let url = FinderRequest(action: "convert.jpeg", paths: urls.map(\.path)).url { NSWorkspace.shared.open(url) }
    }
}
