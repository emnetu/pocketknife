import Foundation

/// Adds one entry to an app's JSON settings, or takes it out, and leaves every other byte of the file as it was.
enum ConfigText {
    static let list = "mcpServers"

    /// What the entry holds now. Throws when the file isn't something this can safely add to.
    static func entry(_ name: String, in text: String) throws -> JSON? {
        if text.allSatisfy(\.isWhitespace) { return nil }
        let whole = try read(text)
        guard let servers = whole[list] else { return nil }
        guard servers.pairs != nil else { throw Problem("Its \(list) isn’t a list this can add to.") }
        return servers[name]
    }
    private static func read(_ text: String) throws -> JSON {
        let whole: JSON
        do { whole = try JSON.read(text) } catch { throw Problem("It has a mistake in it: \(error.localizedDescription)") }
        guard let pairs = whole.pairs else { throw Problem("It isn’t a settings file this can read.") }
        guard pairs.filter({ $0.key == list }).count < 2, (whole[list]?.pairs).map({ p in Set(p.map(\.key)).count == p.count }) ?? true else { throw Problem("It lists the same thing twice.") }
        return whole
    }

    static func adding(_ name: String, _ entry: JSON, to text: String) throws -> String {
        if text.allSatisfy(\.isWhitespace) { return JSON.map([list: .object([.init(key: name, value: entry)])]).written(indent: "  ") + "\n" }
        let before = try read(text); var b = Array(text.utf8), top = Members(b, at: 0)
        let step = indent(b, top) ?? "  ", newline = b.contains(10) ? "\n" : nil
        func written(_ value: JSON, _ level: Int) -> String { newline == nil ? value.written(indent: nil) : value.written(indent: step, level: level) }
        if let i = top.list.firstIndex(where: { $0.key == list }) {
            guard before[list]?.pairs != nil else { throw Problem("Its \(list) isn’t a list this can add to.") }
            let inner = Members(b, at: top.list[i].value.lowerBound)
            if let old = inner.list.first(where: { $0.key == name }) { b.replaceSubrange(old.value, with: Array(written(entry, 2).utf8)) }
            else { insert(name, written(entry, 2), into: &b, inner, step, newline, level: 2) }
        } else { insert(list, written(.object([.init(key: name, value: entry)]), 1), into: &b, top, step, newline, level: 1) }
        let after = String(decoding: b, as: UTF8.self)
        // Read back before it's used: ours is in it, and everything else is still exactly the same.
        guard let now = try? read(after), now[list]?[name] == entry, without(name, now) == without(name, before) else { throw Problem("The change didn’t come out right, so nothing was saved.") }
        return after
    }

    static func removing(_ name: String, from text: String) throws -> String {
        guard try entry(name, in: text) != nil else { return text }
        let before = try read(text); var b = Array(text.utf8); let top = Members(b, at: 0)
        guard let servers = top.list.first(where: { $0.key == list }) else { return text }
        let inner = Members(b, at: servers.value.lowerBound)
        guard let i = inner.list.firstIndex(where: { $0.key == name }) else { return text }
        // With it go one comma and the space around it.
        if i > 0 { b.removeSubrange(inner.list[i - 1].value.upperBound..<inner.list[i].value.upperBound) }
        else if inner.list.count > 1 { b.removeSubrange(inner.list[0].start..<inner.list[1].start) }
        else { b.removeSubrange(inner.open + 1..<inner.close) }
        let after = String(decoding: b, as: UTF8.self)
        guard let now = try? read(after), now[list]?[name] == nil, without(name, now) == without(name, before) else { throw Problem("The change didn’t come out right, so nothing was saved.") }
        return after
    }

    /// Everything but our entry. An empty list counts as none, since adding to a file without one makes it.
    private static func without(_ name: String, _ whole: JSON) -> JSON {
        .object((whole.pairs ?? []).compactMap { pair in
            guard pair.key == list, let servers = pair.value.pairs else { return pair }
            let left = servers.filter { $0.key != name }
            return left.isEmpty ? nil : .init(key: list, value: .object(left))
        })
    }

    private static func insert(_ key: String, _ value: String, into b: inout [UInt8], _ members: Members, _ step: String, _ newline: String?, level: Int) {
        let gap = newline.map { $0 + String(repeating: step, count: level) } ?? "", line = gap + JSON.quoted(key) + ": " + value
        if let last = members.list.last { b.insert(contentsOf: Array(("," + line).utf8), at: last.value.upperBound) }
        else { b.replaceSubrange(members.open + 1..<members.close, with: Array((line + (newline.map { $0 + String(repeating: step, count: level - 1) } ?? "")).utf8)) }
    }
    /// How far in the file's own lines start.
    private static func indent(_ b: [UInt8], _ top: Members) -> String? {
        guard let first = top.list.first else { return nil }
        let space = b[(top.open + 1)..<first.start]
        guard let line = space.lastIndex(of: 10) else { return nil }
        let found = String(decoding: space[(line + 1)...], as: UTF8.self); return found.isEmpty ? nil : found
    }

    /// Where each member of an object begins and ends. Only for text that has already been read as JSON without a mistake.
    private struct Members {
        struct One { let key: String, start: Int, value: Range<Int> }
        var list: [One] = [], open = 0, close = 0
        init(_ b: [UInt8], at from: Int) {
            var i = from
            while i < b.count, b[i] != UInt8(ascii: "{") { i += 1 }
            open = i; i += 1
            func skip(_ i: inout Int) { while i < b.count, [32, 9, 10, 13].contains(b[i]) { i += 1 } }
            func string(_ i: inout Int) { i += 1; while i < b.count, b[i] != UInt8(ascii: "\"") { i += b[i] == UInt8(ascii: "\\") ? 2 : 1 }; i += 1 }
            while i < b.count {
                skip(&i)
                if i < b.count, b[i] == UInt8(ascii: ",") { i += 1; continue }
                guard i < b.count, b[i] == UInt8(ascii: "\"") else { break }
                let start = i; string(&i)
                let key = (try? JSON.read(String(decoding: b[start..<i], as: UTF8.self)))?.text ?? ""
                skip(&i); i += 1; skip(&i)
                let value = i
                if b[i] == UInt8(ascii: "\"") { string(&i) } else if b[i] == UInt8(ascii: "{") || b[i] == UInt8(ascii: "[") {
                    var depth = 0
                    repeat {
                        switch b[i] {
                        case UInt8(ascii: "\""): string(&i); continue
                        case UInt8(ascii: "{"), UInt8(ascii: "["): depth += 1
                        case UInt8(ascii: "}"), UInt8(ascii: "]"): depth -= 1
                        default: break
                        }
                        i += 1
                    } while depth > 0 && i < b.count
                } else { while i < b.count, ![UInt8(ascii: ","), UInt8(ascii: "}"), 32, 9, 10, 13].contains(b[i]) { i += 1 } }
                list.append(One(key: key, start: start, value: value..<i))
            }
            close = i
        }
    }
}
