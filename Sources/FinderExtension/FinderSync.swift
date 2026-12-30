import Cocoa
import FinderSync
import Registry

@objc(FinderSync)
final class FinderSync: FIFinderSync {
    /// Finder rebuilds the menu in its own process and brings back only each item's tag.
    private var offered: [FileMenu.Item] = []

    override init() {
        super.init()
        FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/")]
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        guard menuKind == .contextualMenuForItems, let urls = FIFinderSyncController.default().selectedItemURLs(), !urls.isEmpty else { return nil }
        let content = FileMenu(urls: urls)
        offered = []
        let menu = NSMenu(title: "")
        if !content.convert.isEmpty {
            let convert = NSMenu(title: "")
            for section in content.convert {
                if let title = section.title {
                    if !convert.items.isEmpty { convert.addItem(.separator()) }
                    let header = NSMenuItem(title: title, action: nil, keyEquivalent: ""); header.isEnabled = false
                    convert.addItem(header)
                }
                section.items.forEach { add($0, to: convert) }
            }
            attach(convert, as: "Convert to", to: menu)
        }
        let more = NSMenu(title: "")
        content.actions.forEach { add($0, to: more) }
        if !more.items.isEmpty { more.addItem(.separator()) }
        add(.init(title: "More…", action: "open", paths: urls.map(\.path)), to: more)
        attach(more, as: AppInfo.name, to: menu)
        return menu
    }

    private func attach(_ submenu: NSMenu, as title: String, to menu: NSMenu) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        menu.addItem(item)
    }

    private func add(_ item: FileMenu.Item, to menu: NSMenu) {
        let entry = NSMenuItem(title: item.title, action: #selector(run(_:)), keyEquivalent: "")
        entry.target = self
        entry.tag = offered.count
        offered.append(item)
        menu.addItem(entry)
    }

    @objc func run(_ sender: NSMenuItem) {
        guard offered.indices.contains(sender.tag) else { return }
        let item = offered[sender.tag]
        if let url = FinderRequest(action: item.action, paths: item.paths).url { NSWorkspace.shared.open(url) }
    }
}
