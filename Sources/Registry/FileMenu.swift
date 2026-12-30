import Foundation

/// The right-click menu for a selection. Finder, the Services menu and the drop zone all show this same one.
public struct FileMenu: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        public let title: String
        public let action: String
        /// Only the files this item applies to, which in a mixed selection can be some of them.
        public let paths: [String]
        public init(title: String, action: String, paths: [String]) { self.title = title; self.action = action; self.paths = paths }
    }
    public struct Section: Equatable, Sendable {
        /// Set only when a mixed selection needs telling apart, such as "2 images".
        public let title: String?
        public let items: [Item]
    }

    public let convert: [Section]
    public let actions: [Item]

    public init(urls: [URL]) {
        let files = urls.map { (url: $0, kind: FileKind(url: $0)) }
        let kinds = FileKind.allCases.filter { kind in files.contains { $0.kind == kind } }

        convert = kinds.compactMap { kind in
            let mine = files.filter { $0.kind == kind }.map(\.url)
            guard let tool = Tools.converter(for: kind) else { return nil }
            let offered = tool.settings.first { $0.id == "format" }
            let items = Format.targets(for: kind)
                .filter { offered?.allows(.text($0.rawValue)) == true }
                .filter { format in !mine.allSatisfy { format.matches($0.pathExtension) } }
                .map { Item(title: $0.title, action: "convert:\($0.rawValue)", paths: mine.map(\.path)) }
            return items.isEmpty ? nil : Section(title: kinds.count > 1 ? kind.counted(mine.count) : nil, items: items)
        }
        let fit = Tools.ready.filter { $0.takes(files.map(\.kind)) }, quick = fit.filter { $0.places.contains(.finder) }.prefix(5)
        actions = quick.map { Item(title: $0.name, action: "tool:\($0.id)", paths: urls.map(\.path)) }
            // The rest are one step away, with these files already in hand.
            + (fit.count > quick.count ? [Item(title: "More", action: "open", paths: urls.map(\.path))] : [])
    }
}

/// What a menu item asks for, once checked against the registry.
public enum FileAction: Equatable, Sendable {
    case convert(Format), tool(String), ask, open

    public init?(_ raw: String) {
        let parts = raw.split(separator: ":", maxSplits: 1).map(String.init)
        switch (parts.first, parts.count > 1 ? parts[1] : nil) {
        case ("convert", let id?): guard let f = Format(rawValue: id) else { return nil }; self = .convert(f)
        case ("tool", let id?): guard Tools.find(id) != nil else { return nil }; self = .tool(id)
        case ("ask", nil): self = .ask
        case ("open", nil): self = .open
        default: return nil
        }
    }
}
