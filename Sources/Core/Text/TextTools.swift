import CoreImage
import CryptoKit
import Foundation
import NaturalLanguage
import PDFKit
import Registry

/// One result of a text tool.
public struct TextResult: Equatable, Sendable, Identifiable {
    public enum Style: Equatable, Sendable { case words, code, secret, picture(Data), changes([Change]) }
    public struct Change: Equatable, Sendable { public enum Kind: Sendable { case same, added, removed }; public let kind: Kind, text: String }
    public let title: String, text: String, style: Style
    public var id: String { title }
    public init(_ title: String, _ text: String, _ style: Style = .words) { self.title = title; self.text = text; self.style = style }
}

/// Small tools that turn text into other text at once, on this Mac.
public enum TextTools {
    /// What the tool asks for. A tool with no boxes makes something new each time.
    public struct Box: Sendable { public let title: String, hint: String }
    public static func boxes(_ id: String) -> [Box] {
        switch id {
        case "json-formatter": [.init(title: "JSON", hint: "Paste JSON here")]
        case "base64": [.init(title: "Text", hint: "Text to encode, or Base64 to decode")]
        case "hash-generator": [.init(title: "Text", hint: "Type or paste text, or drop a file")]
        case "jwt-decoder": [.init(title: "Token", hint: "Paste a token that starts with eyJ")]
        case "timestamp-converter": [.init(title: "Time", hint: "1767225600, 2026-01-01 or tomorrow at 9")]
        case "diff-checker": [.init(title: "Before", hint: "The old text"), .init(title: "After", hint: "The new text")]
        case "regex-tester": [.init(title: "Pattern", hint: #"\b[A-Z]\w+"#), .init(title: "Text", hint: "Text to search")]
        case "clean-links": [.init(title: "Links", hint: "Paste one link or many")]
        case "unicode-inspector": [.init(title: "Text", hint: "Paste text to look inside")]
        case "csv-json": [.init(title: "CSV or JSON", hint: "Paste a table or a list")]
        case "word-counter": [.init(title: "Text", hint: "Type, paste or drop a document")]
        case "case-converter": [.init(title: "Text", hint: "Some words to change")]
        case "qr-code": [.init(title: "Text or link", hint: "https://example.com")]
        default: []
        }
    }

    public static func run(_ id: String, _ text: [String], _ settings: SettingValues = [:], now: Date = .now) throws -> [TextResult] {
        let first = text.first ?? "", trimmed = first.trimmingCharacters(in: .whitespacesAndNewlines)
        if !boxes(id).isEmpty, trimmed.isEmpty, id != "diff-checker" { return [] }
        switch id {
        case "json-formatter":
            let json = try JSON.read(first), indent = ["2": "  ", "4": "    ", "tab": "\t"][settings["indent"]?.text ?? "2"]
            return [.init("Result", json.written(indent: indent, sorted: settings["sort"]?.flag ?? false), .code)]
        case "base64": return try base64(first, settings["do"]?.text ?? "encode", web: settings["web"]?.flag ?? false)
        case "hash-generator": return hashes { hasher in hasher(Data(first.utf8)) }
        case "jwt-decoder": return try token(trimmed, now: now)
        case "timestamp-converter": return try time(trimmed, now: now)
        case "diff-checker":
            guard text.count > 1, !(first.isEmpty && text[1].isEmpty) else { return [] }
            return diff(first, text[1])
        case "regex-tester": return try regex(first, text.count > 1 ? text[1] : "", settings)
        case "clean-links": return try [.init("Clean links", links(first), .code)]
        case "unicode-inspector": return characters(first)
        case "csv-json":
            if trimmed.hasPrefix("[") || trimmed.hasPrefix("{") { return [.init("CSV", try CSV.from(JSON.read(first)), .code)] }
            return [.init("JSON", try CSV.toJSON(first).written(indent: "  "), .code)]
        case "word-counter": return count(first)
        case "case-converter": return cases(first)
        case "qr-code": return try [.init("QR code", trimmed, .picture(qr(trimmed)))]
        case "uuid-generator":
            let n = Int(settings["count"]?.number ?? 1), upper = settings["upper"]?.flag ?? false
            let ids = (0..<max(1, n)).map { _ in settings["kind"]?.text == "7" ? ordered(now) : UUID().uuidString }
            return [.init(n == 1 ? "UUID" : "UUIDs", ids.map { upper ? $0.uppercased() : $0.lowercased() }.joined(separator: "\n"), .code)]
        case "lorem-ipsum": return [.init("Text", lorem(settings["unit"]?.text ?? "paragraphs", Int(settings["count"]?.number ?? 3)))]
        case "password-generator": return password(settings)
        default: throw Problem("That tool isn't available in this version.")
        }
    }

    // MARK: Base64 and hashes

    private static func base64(_ text: String, _ way: String, web: Bool) throws -> [TextResult] {
        if way == "encode" {
            var out = Data(text.utf8).base64EncodedString()
            if web { out = out.replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
            return [.init("Base64", out, .code)]
        }
        guard let data = decoded(text) else { throw Problem("This isn't valid Base64.") }
        guard let words = String(data: data, encoding: .utf8) else { throw Problem("This holds \(data.count) bytes that aren't text, such as a picture or a file.") }
        return [.init("Text", words)]
    }
    /// Takes both alphabets, missing padding, line breaks and a data: prefix.
    static func decoded(_ text: String) -> Data? {
        var t = text.filter { !$0.isWhitespace }
        if t.hasPrefix("data:"), let comma = t.firstIndex(of: ",") { t = String(t[t.index(after: comma)...]) }
        t = t.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/").trimmingCharacters(in: .init(charactersIn: "="))
        return Data(base64Encoded: t + String(repeating: "=", count: (4 - t.count % 4) % 4))
    }

    private static func hashes(_ feed: (_ add: (Data) -> Void) throws -> Void) rethrows -> [TextResult] {
        var a = SHA256(), b = SHA512(), c = Insecure.SHA1(), d = Insecure.MD5()
        try feed { data in a.update(data: data); b.update(data: data); c.update(data: data); d.update(data: data) }
        func hex(_ digest: some Sequence<UInt8>) -> String { digest.map { String(format: "%02x", $0) }.joined() }
        return [.init("SHA-256", hex(a.finalize()), .code), .init("SHA-512", hex(b.finalize()), .code), .init("SHA-1", hex(c.finalize()), .code), .init("MD5", hex(d.finalize()), .code)]
    }
    /// Read a piece at a time, so a huge file doesn't fill the memory.
    public static func hashes(of file: URL) throws -> [TextResult] {
        guard FileKind(url: file) != .folder, let handle = try? FileHandle(forReadingFrom: file) else { throw Problem("“\(file.lastPathComponent)” can't be read.") }
        defer { try? handle.close() }
        return try hashes { add in
            while let piece = try autoreleasepool(invoking: { try handle.read(upToCount: 4 << 20) }), !piece.isEmpty { try Task.checkCancellation(); add(piece) }
        }
    }

    // MARK: Tokens and times

    private static func token(_ text: String, now: Date) throws -> [TextResult] {
        let parts = text.replacingOccurrences(of: "Bearer ", with: "").split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let head = decoded(parts[0]).flatMap({ String(data: $0, encoding: .utf8) }), let body = decoded(parts[1]).flatMap({ String(data: $0, encoding: .utf8) }) else { throw Problem("This doesn't look like a JSON Web Token. It should have three parts with dots between them.") }
        let payload = try JSON.read(body)
        var results = [TextResult("Header", try JSON.read(head).written(indent: "  "), .code), .init("Contents", payload.written(indent: "  "), .code)]
        if case .object(let pairs) = payload {
            let times = pairs.compactMap { p -> String? in
                guard let title = ["iat": "Issued", "nbf": "Valid from", "exp": "Expires"][p.key], case .number(let raw) = p.value, let seconds = Double(raw) else { return nil }
                let date = Date(timeIntervalSince1970: seconds)
                return "\(p.key == "exp" && date < now ? "Expired" : title) \(date.formatted(date: .abbreviated, time: .shortened))"
            }
            if !times.isEmpty { results.append(.init("Dates", times.joined(separator: "\n"))) }
        }
        return results + [.init("Signature", "Not checked. Anyone can write a token like this, so don't trust its contents without checking the signature on your server.")]
    }

    private static func time(_ text: String, now: Date) throws -> [TextResult] {
        let date: Date
        if let number = Double(text) {
            // The size gives the unit away: seconds, then thousandths, then millionths.
            let scale = abs(number) >= 1e17 ? 1e9 : abs(number) >= 1e14 ? 1e6 : abs(number) >= 1e11 ? 1e3 : 1
            date = Date(timeIntervalSince1970: number / scale)
        } else if text.lowercased() == "now" { date = now }
        else if let exact = (try? Date(text, strategy: .iso8601)) ?? (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) { date = exact }
        else if let day = try? Date(text, strategy: Date.ISO8601FormatStyle(timeZone: .current).year().month().day()) { date = day }
        else if let found = try NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue).firstMatch(in: text, range: NSRange(text.startIndex..., in: text))?.date { date = found }
        else { throw Problem("“\(text.prefix(40))” isn't a time this tool can read. Try 1767225600 or 2026-01-01.") }
        let seconds = date.timeIntervalSince1970
        guard abs(seconds) < 1e12 else { throw Problem("That time is too far away to show.") }
        var utc = Date.FormatStyle(date: .complete, time: .standard); utc.timeZone = .gmt
        return [.init("Here", date.formatted(date: .complete, time: .standard)), .init("UTC", date.formatted(utc)), .init("ISO 8601", date.formatted(.iso8601), .code),
                .init("Seconds", String(Int(seconds.rounded(.down))), .code), .init("Milliseconds", String(Int((seconds * 1000).rounded())), .code), .init("From now", RelativeDateTimeFormatter().localizedString(for: date, relativeTo: now))]
    }

    // MARK: Comparing and searching

    private static func diff(_ old: String, _ new: String) -> [TextResult] {
        let a = old.components(separatedBy: .newlines), b = new.components(separatedBy: .newlines)
        if a == b { return [.init("Result", "The two are the same.")] }
        var gone = Set<Int>(), fresh = Set<Int>()
        for step in b.difference(from: a) { switch step { case .remove(let i, _, _): gone.insert(i); case .insert(let i, _, _): fresh.insert(i) } }
        var lines: [TextResult.Change] = [], i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, gone.contains(i) { lines.append(.init(kind: .removed, text: a[i])); i += 1 }
            else if j < b.count, fresh.contains(j) { lines.append(.init(kind: .added, text: b[j])); j += 1 }
            else { lines.append(.init(kind: .same, text: b[j])); i += 1; j += 1 }
        }
        let text = lines.map { ($0.kind == .added ? "+ " : $0.kind == .removed ? "- " : "  ") + $0.text }.joined(separator: "\n")
        return [.init("\(fresh.count) added, \(gone.count) removed", text, .changes(lines))]
    }

    private static func regex(_ pattern: String, _ text: String, _ settings: SettingValues) throws -> [TextResult] {
        var options: NSRegularExpression.Options = []
        if settings["case"]?.flag == true { options.insert(.caseInsensitive) }
        if settings["lines"]?.flag == true { options.insert(.anchorsMatchLines) }
        guard let engine = try? NSRegularExpression(pattern: pattern, options: options) else { throw Problem("This pattern isn't complete. Check for a missing bracket or a stray backslash.") }
        guard !text.isEmpty else { return [] }
        // Some patterns take practically forever on some texts, so there's a limit.
        let whole = text as NSString, deadline = Date.now.addingTimeInterval(2)
        var found: [String] = [], count = 0, late = false
        engine.enumerateMatches(in: text, options: .reportProgress, range: NSRange(location: 0, length: whole.length)) { match, _, stop in
            if Date.now > deadline { late = true; stop.pointee = true; return }
            guard let match else { return }
            count += 1
            guard found.count < 500 else { return }
            let groups = (1..<max(1, match.numberOfRanges)).map { match.range(at: $0).location == NSNotFound ? "" : whole.substring(with: match.range(at: $0)) }
            found.append(whole.substring(with: match.range) + (groups.isEmpty ? "" : "\n" + groups.enumerated().map { "   Group \($0.offset + 1): \($0.element)" }.joined(separator: "\n")))
        }
        if late { throw Problem("This pattern takes too long on this text. Look for one repeat inside another, such as (a+)+.") }
        return [.init(count == 0 ? "No matches" : count == 1 ? "1 match" : "\(count) matches", found.joined(separator: "\n"), .code)]
    }

    // MARK: Links

    private static let trackers: Set<String> = ["fbclid", "gclid", "gclsrc", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "twclid", "ttclid", "igshid", "igsh", "mc_cid", "mc_eid", "_hsenc", "_hsmi", "mkt_tok", "vero_id", "oly_enc_id", "oly_anon_id", "rb_clickid", "s_cid", "wickedid", "ref_src", "ref_url", "spm", "scm", "cmpid", "trk", "trkinfo", "_ga", "_gl", "srsltid"]
    static func links(_ text: String) throws -> String {
        let whole = text as NSString, found = try NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue).matches(in: text, range: NSRange(location: 0, length: whole.length)).filter { ["http", "https"].contains($0.url?.scheme?.lowercased()) }
        guard !found.isEmpty else { throw Problem("There's no web link in this text.") }
        var out = text
        for match in found.reversed() { if let url = match.url, let range = Range(match.range, in: out) { out.replaceSubrange(range, with: clean(url).absoluteString) } }
        return out
    }
    static func clean(_ url: URL, depth: Int = 0) -> URL {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false), let host = parts.host?.lowercased() else { return url }
        let items = parts.percentEncodedQueryItems ?? []
        // Some sites wrap every link in one of their own that counts the click.
        let wraps = ["www.google.com/url": ["q", "url"], "l.facebook.com/l.php": ["u"], "lm.facebook.com/l.php": ["u"], "l.instagram.com/": ["u"], "www.youtube.com/redirect": ["q"], "out.reddit.com/": ["url"], "slack-redir.net/link": ["url"], "www.linkedin.com/safety/go": ["url"]]
        for (place, names) in wraps where depth < 3 && (host + parts.path).hasPrefix(place) {
            if let inside = items.first(where: { names.contains($0.name) })?.value?.removingPercentEncoding.flatMap(URL.init(string:)), ["http", "https"].contains(inside.scheme) { return clean(inside, depth: depth + 1) }
        }
        let under = { (site: String) in host == site || host.hasSuffix("." + site) }
        let isShop = host.split(separator: ".").contains("amazon")
        if isShop, let id = parts.path.range(of: #"/(dp|gp/product)/[A-Z0-9]{10}"#, options: .regularExpression) { parts.path = String(parts.path[id]); parts.query = nil; return parts.url ?? url }
        let kept = items.filter { item in
            let name = item.name.lowercased()
            if name.hasPrefix("utm_") || trackers.contains(name) { return false }
            if name == "si" || name == "feature" || name == "pp", under("youtube.com") || under("youtu.be") || under("spotify.com") { return false }
            if name == "s" || name == "t", under("twitter.com") || under("x.com") { return false }
            return true
        }
        if kept.count != items.count { parts.percentEncodedQueryItems = kept.isEmpty ? nil : kept }
        return parts.url ?? url
    }

    // MARK: Characters

    private static func characters(_ text: String) -> [TextResult] {
        let scalars = Array(text.unicodeScalars)
        var hidden: [String: Int] = [:]
        let lines = scalars.prefix(1_000).map { s in
            let name = s.properties.name ?? s.properties.nameAlias ?? "Unnamed", code = "U+" + String(format: "%04X", s.value), kind = s.properties.generalCategory
            let shows = ![.control, .format, .lineSeparator, .paragraphSeparator, .spaceSeparator, .surrogate, .privateUse].contains(kind)
            return "\(shows ? String(Character(s)) : " ")\t\(code)\t\(name.capitalized)"
        }
        for s in scalars where s.properties.generalCategory == .format || s.value == 0xA0 || s.value == 0x202F || (s.properties.isWhitespace && s.value > 0x7F) { hidden[(s.properties.name ?? "Unnamed").capitalized, default: 0] += 1 }
        var results = [TextResult("Hidden characters", hidden.isEmpty ? "None" : hidden.sorted { $0.key < $1.key }.map { "\($0.value) × \($0.key)" }.joined(separator: "\n"))]
        results.append(.init("Size", "\(text.count) characters, \(scalars.count) code points, \(text.utf8.count) bytes in UTF-8"))
        results.append(.init(scalars.count > 1_000 ? "First 1,000 code points" : "Code points", lines.joined(separator: "\n"), .code))
        if !hidden.isEmpty {
            // Joined emoji need their joiners, so those stay.
            let plain = String(String.UnicodeScalarView(scalars.enumerated().compactMap { i, s in
                if s.value == 0x200D, i > 0, i + 1 < scalars.count, scalars[i - 1].properties.isEmoji || scalars[i - 1].value == 0xFE0F { return s }
                if s.properties.generalCategory == .format { return nil }
                return s.properties.isWhitespace && s.value > 0x7F && s.value != 0x2028 && s.value != 0x2029 ? " " : s
            }))
            results.append(.init("Without them", plain))
        }
        return results
    }

    private static func count(_ text: String) -> [TextResult] {
        func pieces(_ unit: NLTokenUnit) -> [String] { let t = NLTokenizer(unit: unit); t.string = text; return t.tokens(for: text.startIndex..<text.endIndex).map { String(text[$0]) } }
        let words = pieces(.word).filter { $0.contains { $0.isLetter || $0.isNumber } }, sentences = pieces(.sentence).filter { $0.contains { $0.isLetter || $0.isNumber } }
        let paragraphs = text.components(separatedBy: .newlines).filter { $0.contains { !$0.isWhitespace } }
        func minutes(_ pace: Double) -> String { let s = Double(words.count) / pace * 60; return s < 60 ? "\(max(words.isEmpty ? 0 : 1, Int(s.rounded()))) seconds" : "\(Int((s / 60).rounded())) min" }
        let common = Dictionary(grouping: words.map { $0.lowercased() }.filter { $0.count > 3 }) { $0 }.mapValues(\.count).filter { $0.value > 1 }.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.prefix(5)
        var out: [TextResult] = [.init("Words", words.count.formatted()), .init("Characters", text.count.formatted()), .init("Characters without spaces", text.filter { !$0.isWhitespace }.count.formatted()), .init("Sentences", sentences.count.formatted()), .init("Paragraphs", paragraphs.count.formatted()), .init("Time to read", minutes(238)), .init("Time to say", minutes(150))]
        if !common.isEmpty { out.append(.init("Used most", common.map { "\($0.key) (\($0.value))" }.joined(separator: ", "))) }
        return out
    }

    private static func cases(_ text: String) -> [TextResult] {
        /// "HTMLParser v2 is_good" is html, parser, v2, is, good.
        func words(_ line: String) -> [String] {
            line.replacingOccurrences(of: "['’]", with: "", options: .regularExpression)
                .replacingOccurrences(of: #"(?<=\p{Lu})(?=\p{Lu}\p{Ll})|(?<=[\p{Ll}\d])(?=\p{Lu})"#, with: " ", options: .regularExpression)
                .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.map { $0.lowercased() }
        }
        let lines = text.components(separatedBy: "\n"), cap = { (w: String) in w.prefix(1).uppercased() + w.dropFirst() }
        func each(_ make: ([String]) -> String) -> String { lines.map { make(words($0)) }.joined(separator: "\n") }
        let small: Set<String> = ["a", "an", "the", "and", "but", "or", "nor", "for", "so", "yet", "at", "by", "in", "of", "on", "to", "up", "as", "off", "via", "per"]
        let title = lines.map { line in
            let parts = line.lowercased().components(separatedBy: " "), last = parts.lastIndex { !$0.isEmpty }
            return parts.enumerated().map { i, w in i > 0 && i != last && small.contains(w) && !parts[i - 1].hasSuffix(":") ? w : cap(w) }.joined(separator: " ")
        }.joined(separator: "\n")
        var sentence = "", start = true
        for c in text.lowercased() { sentence += start && c.isLetter ? c.uppercased() : String(c); if c.isLetter || c.isNumber { start = false } else if ".!?\n".contains(c) { start = true } }
        sentence = sentence.replacingOccurrences(of: #"\bi\b(?=['’\s])"#, with: "I", options: .regularExpression)
        return [.init("lower case", text.lowercased()), .init("UPPER CASE", text.uppercased()), .init("Title Case", title), .init("Sentence case", sentence),
                .init("camelCase", each { ($0.first ?? "") + $0.dropFirst().map(cap).joined() }, .code), .init("PascalCase", each { $0.map(cap).joined() }, .code),
                .init("snake_case", each { $0.joined(separator: "_") }, .code), .init("kebab-case", each { $0.joined(separator: "-") }, .code), .init("CONSTANT_CASE", each { $0.joined(separator: "_").uppercased() }, .code)]
    }

    // MARK: Making things

    public static func qr(_ text: String) throws -> Data {
        guard let filter = CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data(text.utf8), "inputCorrectionLevel": text.utf8.count > 1_200 ? "L" : "M"]), let code = filter.outputImage else { throw Problem("That's too much text for a QR code. Keep it under about 2,900 characters.") }
        // Whole-number scaling keeps the squares sharp. The white border is part of the standard.
        let scale = max(4, (1024 / code.extent.width).rounded(.down)), big = code.samplingNearest().transformed(by: .init(scaleX: scale, y: scale))
        let edge = scale * 3, frame = big.extent.insetBy(dx: -edge, dy: -edge)
        guard let image = CIContext().createCGImage(big.composited(over: CIImage(color: .white).cropped(to: frame)), from: frame) else { throw Problem("The QR code couldn't be drawn.") }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { throw Problem("The QR code couldn't be drawn.") }
        CGImageDestinationAddImage(destination, image, nil); CGImageDestinationFinalize(destination)
        return data as Data
    }

    /// Version 7 starts with the time, so ids made later sort later.
    static func ordered(_ now: Date) -> String {
        var b = (0..<16).map { _ in UInt8.random(in: 0...255) }
        let ms = UInt64(now.timeIntervalSince1970 * 1000)
        for i in 0..<6 { b[i] = UInt8(truncatingIfNeeded: ms >> (40 - UInt64(i) * 8)) }
        b[6] = b[6] & 0x0F | 0x70; b[8] = b[8] & 0x3F | 0x80
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15])).uuidString
    }

    private static func password(_ settings: SettingValues) -> [TextResult] {
        let length = Int(settings["length"]?.number ?? 20), clear = settings["clear"]?.flag ?? true
        func pool(_ s: String) -> [Character] { Array(clear ? s.filter { !"Il1O0o|`'\"".contains($0) } : s) }
        var groups = [pool("abcdefghijklmnopqrstuvwxyz"), pool("ABCDEFGHIJKLMNOPQRSTUVWXYZ")]
        if settings["digits"]?.flag ?? true { groups.append(pool("0123456789")) }
        if settings["symbols"]?.flag ?? true { groups.append(pool("!@#$%^&*()-_=+[]{};:,.?/|`'\"~")) }
        let all = groups.flatMap { $0 }
        // macOS's own generator is made for secrets. Try until every kind is in there, so none is favoured.
        var word: [Character]
        repeat { word = (0..<max(8, length)).map { _ in all.randomElement()! } } while !groups.allSatisfy { g in word.contains(where: g.contains) }
        let bits = Double(word.count) * log2(Double(all.count))
        return [.init("Password", String(word), .secret), .init("Strength", bits >= 100 ? "Excellent" : bits >= 75 ? "Strong" : bits >= 55 ? "Fair. A few more characters would help." : "Weak. Make it longer.")]
    }

    private static let latin = "lorem ipsum dolor sit amet consectetur adipiscing elit sed do eiusmod tempor incididunt ut labore et dolore magna aliqua enim ad minim veniam quis nostrud exercitation ullamco laboris nisi aliquip ex ea commodo consequat duis aute irure in reprehenderit voluptate velit esse cillum fugiat nulla pariatur excepteur sint occaecat cupidatat non proident sunt culpa qui officia deserunt mollit anim id est laborum".split(separator: " ").map(String.init)
    private static func lorem(_ unit: String, _ count: Int) -> String {
        let count = max(1, count), opening = Array(latin.prefix(8))
        func words(_ n: Int) -> [String] { (0..<n).map { _ in latin.randomElement()! } }
        func sentence(_ first: Bool) -> String {
            var w = first ? opening + words(6) : words(Int.random(in: 6...14))
            if w.count > 8 { w[w.count / 2] += "," }
            w[0] = w[0].prefix(1).uppercased() + w[0].dropFirst()
            return w.joined(separator: " ") + "."
        }
        switch unit {
        case "words": return (count <= 8 ? Array(opening.prefix(count)) : opening + words(count - 8)).joined(separator: " ")
        case "sentences": return (0..<count).map { sentence($0 == 0) }.joined(separator: " ")
        default: return (0..<count).map { p in (0..<Int.random(in: 4...6)).map { sentence(p == 0 && $0 == 0) }.joined(separator: " ") }.joined(separator: "\n\n")
        }
    }
}

/// The words inside a file, whatever kind it is.
public enum Reading {
    public static func text(of file: URL) async throws -> String {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("reading-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let kind = FileKind(url: file)
        if kind == .document, ["txt", "md", "markdown"].contains(file.pathExtension.lowercased()) { return try Documents.text(file) }
        if kind == .document {
            let out = folder.appendingPathComponent("words.txt")
            try await Documents.convert(file, to: .txt, at: out, scratch: folder)
            return try Documents.text(out)
        }
        if kind == .pdf || kind == .image {
            let work = Work(inputs: [file], settings: [:], workspace: folder) { _ in }
            guard let made = try await ExtractText().run(work).first else { return "" }
            return try String(contentsOf: made.file, encoding: .utf8)
        }
        return try Documents.text(file)
    }
}
