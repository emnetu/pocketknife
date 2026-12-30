import Foundation

/// JSON that keeps the order of its keys and every number exactly as written, which macOS's own reader doesn't.
indirect enum JSON: Equatable, Sendable {
    case object([Pair]), array([JSON]), string(String), number(String), flag(Bool), null
    struct Pair: Equatable, Sendable { var key: String, value: JSON }

    static func read(_ text: String) throws -> JSON {
        var reader = Reader(text)
        let value = try reader.value(depth: 0)
        reader.space()
        guard reader.at == reader.b.count else { throw reader.problem("There's something extra after the end") }
        return value
    }

    func written(indent: String?, sorted: Bool = false, level: Int = 0) -> String {
        let line = indent.map { "\n" + String(repeating: $0, count: level + 1) } ?? "", end = indent.map { "\n" + String(repeating: $0, count: level) } ?? ""
        switch self {
        case .object(let pairs):
            if pairs.isEmpty { return "{}" }
            let list = sorted ? pairs.sorted { $0.key < $1.key } : pairs
            return "{" + list.map { line + Self.quoted($0.key) + (indent == nil ? ":" : ": ") + $0.value.written(indent: indent, sorted: sorted, level: level + 1) }.joined(separator: ",") + end + "}"
        case .array(let items): return items.isEmpty ? "[]" : "[" + items.map { line + $0.written(indent: indent, sorted: sorted, level: level + 1) }.joined(separator: ",") + end + "]"
        case .string(let text): return Self.quoted(text)
        case .number(let raw): return raw
        case .flag(let on): return on ? "true" : "false"
        case .null: return "null"
        }
    }

    static func quoted(_ text: String) -> String {
        var out = "\""
        for c in text.unicodeScalars {
            switch c {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case _ where c.value < 0x20: out += String(format: "\\u%04x", c.value)
            default: out.unicodeScalars.append(c)
            }
        }
        return out + "\""
    }

    private struct Reader {
        let b: [UInt8]
        var at = 0
        init(_ text: String) { b = Array(text.utf8); if b.starts(with: [0xEF, 0xBB, 0xBF]) { at = 3 } }

        func problem(_ what: String) -> Problem {
            let before = b[0..<min(at, b.count)], line = before.filter { $0 == 10 }.count + 1
            let column = String(decoding: before.suffix(from: before.lastIndex(of: 10).map { $0 + 1 } ?? 0), as: UTF8.self).count + 1
            return Problem("\(what), at line \(line), character \(column).")
        }
        mutating func space() { while at < b.count, [32, 9, 10, 13].contains(b[at]) { at += 1 } }

        mutating func value(depth: Int) throws -> JSON {
            // Background threads have a small stack, so there has to be a limit well short of it.
            guard depth < 100 else { throw problem("This is nested too deeply to read") }
            space()
            guard at < b.count else { throw problem("The JSON ends too early") }
            switch b[at] {
            case UInt8(ascii: "{"):
                at += 1; var pairs: [Pair] = []; space()
                if at < b.count, b[at] == UInt8(ascii: "}") { at += 1; return .object([]) }
                while true {
                    space()
                    guard at < b.count, b[at] == UInt8(ascii: "\"") else { throw problem("A name in double quotes should be here") }
                    let key = try string(); space()
                    guard at < b.count, b[at] == UInt8(ascii: ":") else { throw problem("A colon is missing after “\(key.prefix(30))”") }
                    at += 1; pairs.append(Pair(key: key, value: try value(depth: depth + 1))); space()
                    if at < b.count, b[at] == UInt8(ascii: ",") { at += 1; continue }
                    if at < b.count, b[at] == UInt8(ascii: "}") { at += 1; return .object(pairs) }
                    throw problem("A comma or a closing } is missing")
                }
            case UInt8(ascii: "["):
                at += 1; var items: [JSON] = []; space()
                if at < b.count, b[at] == UInt8(ascii: "]") { at += 1; return .array([]) }
                while true {
                    items.append(try value(depth: depth + 1)); space()
                    if at < b.count, b[at] == UInt8(ascii: ",") { at += 1; continue }
                    if at < b.count, b[at] == UInt8(ascii: "]") { at += 1; return .array(items) }
                    throw problem("A comma or a closing ] is missing")
                }
            case UInt8(ascii: "\""): return .string(try string())
            case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"): return .number(try number())
            default:
                for (word, value) in [("true", JSON.flag(true)), ("false", .flag(false)), ("null", .null)] where b[at...].starts(with: Array(word.utf8)) { at += word.utf8.count; return value }
                throw problem("This isn't valid JSON")
            }
        }
        mutating func number() throws -> String {
            let start = at
            while at < b.count, "+-.eE0123456789".utf8.contains(b[at]) { at += 1 }
            let raw = String(decoding: b[start..<at], as: UTF8.self)
            guard raw.range(of: #"^-?(0|[1-9]\d*)(\.\d+)?([eE][+-]?\d+)?$"#, options: .regularExpression) != nil else { at = start; throw problem("“\(raw)” isn't a number JSON allows") }
            return raw
        }
        mutating func string() throws -> String {
            at += 1; var out: [UInt8] = []
            while at < b.count {
                let c = b[at]
                switch c {
                case UInt8(ascii: "\""): at += 1; return String(decoding: out, as: UTF8.self)
                case UInt8(ascii: "\\"):
                    guard at + 1 < b.count else { throw problem("The text ends too early") }
                    let next = b[at + 1]; at += 2
                    switch next {
                    case UInt8(ascii: "n"): out.append(10)
                    case UInt8(ascii: "t"): out.append(9)
                    case UInt8(ascii: "r"): out.append(13)
                    case UInt8(ascii: "b"): out.append(8)
                    case UInt8(ascii: "f"): out.append(12)
                    case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"): out.append(next)
                    case UInt8(ascii: "u"):
                        var code = try hex()
                        if (0xD800..<0xDC00).contains(code), at + 1 < b.count, b[at] == UInt8(ascii: "\\"), b[at + 1] == UInt8(ascii: "u") {
                            at += 2; let low = try hex()
                            code = (0xDC00..<0xE000).contains(low) ? 0x10000 + (code - 0xD800) << 10 + (low - 0xDC00) : 0xFFFD
                        }
                        out += Array(String(Unicode.Scalar(code).map(Character.init) ?? "\u{FFFD}").utf8)
                    default: at -= 1; throw problem("“\\\(Character(Unicode.Scalar(next)))” isn't allowed in JSON text")
                    }
                case 0..<32: throw problem("A line break or tab inside text has to be written as \\n or \\t")
                default: out.append(c); at += 1
                }
            }
            throw problem("A closing quote is missing")
        }
        mutating func hex() throws -> UInt32 {
            guard at + 4 <= b.count, let code = UInt32(String(decoding: b[at..<at + 4], as: UTF8.self), radix: 16) else { throw problem("Four hex digits should follow \\u") }
            at += 4; return code
        }
    }
}

enum CSV {
    /// Reads quoted cells, doubled quotes and line breaks inside cells, and works out what separates them.
    static func read(_ text: String) throws -> [[String]] {
        let clean = text.replacingOccurrences(of: "\u{FEFF}", with: "").replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let first = clean.prefix { $0 != "\n" }, mark = [",", ";", "\t", "|"].max { a, b in first.filter { String($0) == a }.count < first.filter { String($0) == b }.count } ?? ","
        let split = Character(mark)
        var rows: [[String]] = [], row: [String] = [], cell = "", quoted = false, chars = Array(clean), i = 0
        if chars.last != "\n" { chars.append("\n") }
        while i < chars.count {
            let c = chars[i]
            if quoted {
                if c == "\"" { if i + 1 < chars.count, chars[i + 1] == "\"" { cell.append("\""); i += 1 } else { quoted = false } } else { cell.append(c) }
            } else if c == "\"", cell.isEmpty { quoted = true }
            else if c == split { row.append(cell); cell = "" }
            else if c == "\n" { row.append(cell); cell = ""; if row != [""] { rows.append(row) }; row = [] }
            else { cell.append(c) }
            i += 1
        }
        guard !quoted else { throw Problem("A closing quote is missing somewhere in this CSV.") }
        return rows
    }
    static func written(_ rows: [[String]]) -> String {
        rows.map { $0.map { $0.contains(where: { ",\"\n\r".contains($0) }) || $0.hasPrefix(" ") || $0.hasSuffix(" ") ? "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : $0 }.joined(separator: ",") }.joined(separator: "\n") + "\n"
    }
    static func toJSON(_ text: String) throws -> JSON {
        let rows = try read(text)
        guard let names = rows.first, !names.isEmpty else { throw Problem("There's nothing here to convert.") }
        return .array(rows.dropFirst().map { row in
            .object(names.enumerated().map { i, name in .init(key: name.isEmpty ? "column\(i + 1)" : name, value: value(i < row.count ? row[i] : "")) })
        })
    }
    /// Only plain numbers become numbers. Codes such as 007 and very long ids stay text.
    private static func value(_ cell: String) -> JSON {
        if cell == "true" || cell == "false" { return .flag(cell == "true") }
        let isNumber = cell.range(of: #"^-?(0|[1-9]\d{0,14})(\.\d{1,12})?$"#, options: .regularExpression) != nil
        return isNumber ? .number(cell) : .string(cell)
    }
    static func from(_ json: JSON) throws -> String {
        let items: [JSON] = if case .array(let a) = json { a } else { [json] }
        guard !items.isEmpty else { throw Problem("This list is empty, so there's nothing to convert.") }
        func cell(_ v: JSON) -> String { switch v { case .string(let s): s; case .null: ""; default: v.written(indent: nil) } }
        if items.allSatisfy({ if case .array = $0 { true } else { false } }) { return written(items.map { if case .array(let r) = $0 { r.map(cell) } else { [] } }) }
        var names: [String] = [], seen = Set<String>()
        let rows = try items.map { item in
            guard case .object(let pairs) = item else { throw Problem("Only a list of objects can become a table.") }
            for p in pairs where seen.insert(p.key).inserted { names.append(p.key) }
            return Dictionary(pairs.map { ($0.key, cell($0.value)) }) { $1 }
        }
        return written([names] + rows.map { row in names.map { row[$0] ?? "" } })
    }
}
