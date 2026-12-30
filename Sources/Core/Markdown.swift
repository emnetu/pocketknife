import Foundation

enum Markdown {
    // MARK: Markdown to HTML

    /// macOS parses the Markdown. This turns its answer into tags.
    static func html(_ text: String) -> String {
        guard let parsed = try? AttributedString(markdown: text, options: .init(allowsExtendedAttributes: false, interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)) else { return "<pre>\(text.escapedForHTML)</pre>" }
        var out = "", open: [(id: Int, close: String)] = []
        for run in parsed.runs {
            // Outermost first: list, item, paragraph.
            let path = (run.presentationIntent?.components ?? []).reversed()
            let ids = path.map(\.identity)
            var keep = 0
            while keep < open.count, keep < ids.count, open[keep].id == ids[keep] { keep += 1 }
            while open.count > keep { out += open.removeLast().close }
            for part in path.dropFirst(keep) {
                let (start, end) = tags(part.kind)
                out += start; open.append((part.identity, end))
            }
            var piece = String(parsed[run.range].characters).escapedForHTML
            let style = run.inlinePresentationIntent ?? []
            if style.contains(.lineBreak) { piece = "<br>" }
            if style.contains(.softBreak) { piece = " " }
            if let image = run.imageURL { piece = "<img src=\"\(image.absoluteString.escapedForHTML)\" alt=\"\(piece)\">" }
            if style.contains(.code) { piece = "<code>\(piece)</code>" }
            if style.contains(.stronglyEmphasized) { piece = "<strong>\(piece)</strong>" }
            if style.contains(.emphasized) { piece = "<em>\(piece)</em>" }
            if style.contains(.strikethrough) { piece = "<s>\(piece)</s>" }
            if let link = run.link { piece = "<a href=\"\(link.absoluteString.escapedForHTML)\">\(piece)</a>" }
            if case .thematicBreak? = path.last?.kind { continue }
            out += piece
        }
        while let last = open.popLast() { out += last.close }
        return out
    }

    private static func tags(_ kind: PresentationIntent.Kind) -> (String, String) {
        switch kind {
        case .paragraph: ("<p>", "</p>\n")
        case .header(let n): ("<h\(n)>", "</h\(n)>\n")
        case .orderedList: ("<ol>", "</ol>\n")
        case .unorderedList: ("<ul>", "</ul>\n")
        case .listItem(let n): ("<li value=\"\(n)\">", "</li>\n")
        case .codeBlock: ("<pre><code>", "</code></pre>\n")
        case .blockQuote: ("<blockquote>", "</blockquote>\n")
        case .thematicBreak: ("<hr>", "\n")
        case .table: ("<table>", "</table>\n")
        case .tableHeaderRow: ("<tr>", "</tr>\n")
        case .tableRow: ("<tr>", "</tr>\n")
        case .tableCell: ("<td>", "</td>")
        @unknown default: ("", "")
        }
    }

    // MARK: HTML to Markdown

    static func from(html: String, name: String) throws -> String {
        // Tidy guesses the text encoding from the bytes, so say it's UTF-8.
        let tagged = "<meta http-equiv=\"Content-Type\" content=\"text/html; charset=utf-8\">"
        let source = html.range(of: "<head>", options: .caseInsensitive).map { html.replacingCharacters(in: $0, with: "<head>" + tagged) } ?? "<html><head>\(tagged)</head><body>\(html)</body></html>"
        guard let page = try? XMLDocument(data: Data(source.utf8), options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever]), let root = page.rootElement() else { throw Problem("“\(name)” can't be read as a web page.") }
        let body = root.elements(forName: "body").first ?? root
        let text = blocks(body, indent: "").joined(separator: "\n\n")
        return text.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    private static let blockTags: Set<String> = ["p", "div", "section", "article", "main", "header", "footer", "nav", "aside", "h1", "h2", "h3", "h4", "h5", "h6", "ul", "ol", "li", "table", "blockquote", "pre", "hr", "figure", "form", "dl", "dt", "dd", "center"]

    private static func blocks(_ element: XMLElement, indent: String) -> [String] {
        var result: [String] = [], loose = ""
        func flush() { let t = tidy(loose); if !t.isEmpty { result.append(t) }; loose = "" }
        for node in element.children ?? [] {
            guard let child = node as? XMLElement, let tag = child.name?.lowercased(), blockTags.contains(tag) else { loose += inline(node); continue }
            flush()
            switch tag {
            case "h1", "h2", "h3", "h4", "h5", "h6":
                let words = tidy(inline(child).replacingOccurrences(of: "**", with: ""))
                if !words.isEmpty { result.append(String(repeating: "#", count: Int(tag.dropFirst())!) + " " + words) }
            case "ul", "ol": result.append(list(child, ordered: tag == "ol"))
            case "table": result.append(table(child))
            case "pre": result.append("```\n" + (child.stringValue ?? "").trimmingCharacters(in: .newlines) + "\n```")
            case "hr": result.append("---")
            case "blockquote": result.append(blocks(child, indent: "").joined(separator: "\n\n").split(separator: "\n", omittingEmptySubsequences: false).map { $0.isEmpty ? ">" : "> " + $0 }.joined(separator: "\n"))
            default: result += blocks(child, indent: "")
            }
        }
        flush()
        return result.filter { !$0.isEmpty }
    }

    private static func list(_ element: XMLElement, ordered: Bool) -> String {
        var number = Int(element.attribute(forName: "start")?.stringValue ?? "") ?? 1, lines: [String] = []
        for child in element.children?.compactMap({ $0 as? XMLElement }) ?? [] {
            // Word processors put a nested list beside its item instead of inside it.
            if ["ul", "ol"].contains(child.name?.lowercased()) { lines.append(list(child, ordered: child.name?.lowercased() == "ol").split(separator: "\n", omittingEmptySubsequences: false).map { "  " + $0 }.joined(separator: "\n")); continue }
            let mark = ordered ? "\(number). " : "- ", pad = String(repeating: " ", count: mark.count)
            let text = blocks(child, indent: "").joined(separator: "\n")
            lines.append(mark + text.split(separator: "\n", omittingEmptySubsequences: false).enumerated().map { $0.offset == 0 || $0.element.isEmpty ? String($0.element) : pad + $0.element }.joined(separator: "\n"))
            number += 1
        }
        return lines.joined(separator: "\n")
    }

    private static func table(_ element: XMLElement) -> String {
        let rows = ((try? element.nodes(forXPath: ".//tr")) ?? []).compactMap { row in
            (row as? XMLElement)?.children?.compactMap { $0 as? XMLElement }.filter { ["td", "th"].contains($0.name?.lowercased()) }.map { cell in
                blocks(cell, indent: "").joined(separator: " ").replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "|", with: "\\|")
            }
        }
        guard let width = rows.map(\.count).max(), width > 0 else { return "" }
        var lines = rows.map { "| " + ($0 + Array(repeating: "", count: width - $0.count)).joined(separator: " | ") + " |" }
        lines.insert("|" + String(repeating: " --- |", count: width), at: 1)
        return lines.joined(separator: "\n")
    }

    private static func inline(_ node: XMLNode) -> String {
        if node.kind == .text { return escape((node.stringValue ?? "").replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)) }
        guard let element = node as? XMLElement, let tag = element.name?.lowercased() else { return "" }
        let inside = (element.children ?? []).map(inline).joined()
        switch tag {
        case "script", "style", "head", "title", "noscript": return ""
        case "br": return "  \n"
        case "b", "strong": return wrap(inside, "**")
        case "i", "em": return wrap(inside, "*")
        case "s", "del", "strike": return wrap(inside, "~~")
        case "code", "tt", "kbd": return "`" + (element.stringValue ?? "") + "`"
        case "a":
            guard let link = element.attribute(forName: "href")?.stringValue, !link.isEmpty, !tidy(inside).isEmpty else { return inside }
            return "[\(tidy(inside))](\(link.replacingOccurrences(of: " ", with: "%20")))"
        case "img":
            guard let source = element.attribute(forName: "src")?.stringValue, !source.hasPrefix("data:"), !source.hasPrefix("file:") else { return "" }
            return "![\(element.attribute(forName: "alt")?.stringValue ?? "")](\(source))"
        default: return inside
        }
    }
    /// The marks have to touch the words, or they're read as plain asterisks.
    private static func wrap(_ text: String, _ mark: String) -> String {
        let core = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !core.isEmpty else { return text }
        return (text.first!.isWhitespace ? " " : "") + mark + core + mark + (text.last!.isWhitespace ? " " : "")
    }
    private static func escape(_ text: String) -> String { text.replacingOccurrences(of: "([\\\\`*_\\[\\]])", with: "\\\\$1", options: .regularExpression) }
    private static func tidy(_ text: String) -> String {
        text.replacingOccurrences(of: "****", with: "").replacingOccurrences(of: "[ \\t]+(?=[^ \\n])", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Reads the structure of a .docx: headings, lists, tables, links and emphasis. macOS's own converter loses the headings.
final class Word: NSObject, XMLParserDelegate {
    static func html(_ file: URL) async throws -> String {
        let bad = Problem("“\(file.lastPathComponent)” can't be opened. It may be damaged or protected with a password.")
        let main = try await part("word/document.xml", of: file)
        guard !main.isEmpty else { throw bad }
        let reader = Word()
        async let styles = part("word/styles.xml", of: file), numbers = part("word/numbering.xml", of: file), links = part("word/_rels/document.xml.rels", of: file)
        for data in try await [styles, numbers, links] where !data.isEmpty { reader.parse(data) }
        guard reader.parse(main) else { throw bad }
        reader.closeLists(to: 0)
        return reader.out
    }
    /// The font a document uses when a paragraph doesn't say, which Quick Look leaves out.
    static func defaultFont(_ file: URL) async -> String {
        let reader = Word()
        if file.pathExtension.lowercased() == "docx", let styles = try? await part("word/styles.xml", of: file), !styles.isEmpty { reader.parse(styles) }
        let name = (reader.font ?? "").filter { $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" }
        return name.isEmpty ? "Calibri, \"Helvetica Neue\", sans-serif" : "\"\(name)\", \"Helvetica Neue\", sans-serif"
    }
    private static func part(_ name: String, of file: URL) async throws -> Data {
        let text = Lines()
        do { try await Helper.run(URL(fileURLWithPath: "/usr/bin/unzip"), ["-p", file.path, name]) { text.add($0) } } catch is HelperFailed { return Data() }
        return Data(text.all.utf8)
    }
    @discardableResult private func parse(_ data: Data) -> Bool { let p = XMLParser(data: data); p.delegate = self; p.shouldResolveExternalEntities = false; return p.parse() }

    private var out = "", font: String?
    private var heading: [String: Int] = [:], styleID = "", links: [String: String] = [:]
    private var abstract = "", num = "", level = "", formats: [String: String] = [:], abstractOf: [String: String] = [:]
    private var paragraph = "", style = "", listLevel = 0, listID: String?, bold = false, italic = false, struck = false, inRunSettings = false, inText = false, link: String?
    private var lists: [String] = [], depth: [String] = []

    private func closeLists(to n: Int) { while lists.count > n { out += "</li></\(lists.removeLast())>\n" } }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
        depth.append(name)
        let value = a["w:val"], on = value.map { !["0", "false", "none"].contains($0) } ?? true
        switch name {
        case "Relationship": if a["TargetMode"] == "External" { links[a["Id"] ?? ""] = a["Target"] }
        case "w:rFonts" where depth.contains("w:docDefaults"): font = a["w:ascii"]
        case "w:style": styleID = a["w:styleId"] ?? ""
        case "w:name" where depth.dropLast().last == "w:style":
            let n = (value ?? "").lowercased()
            if n == "title" { heading[styleID] = 1 } else if n.hasPrefix("heading "), let h = Int(n.dropFirst(8)) { heading[styleID] = min(6, h) }
        case "w:abstractNum": abstract = a["w:abstractNumId"] ?? ""
        case "w:lvl": level = a["w:ilvl"] ?? ""
        case "w:numFmt": formats["\(abstract)/\(level)"] = value
        case "w:num": num = a["w:numId"] ?? ""
        case "w:abstractNumId": abstractOf[num] = value
        case "w:p": paragraph = ""; style = ""; listID = nil; listLevel = 0
        case "w:pStyle": style = value ?? ""
        case "w:ilvl": listLevel = min(8, max(0, Int(value ?? "") ?? 0))
        case "w:numId" where depth.contains("w:p"): listID = value == "0" ? nil : value
        case "w:r": bold = false; italic = false; struck = false
        case "w:b" where depth.contains("w:r"): bold = on
        case "w:i" where depth.contains("w:r"): italic = on
        case "w:strike" where depth.contains("w:r"): struck = on
        case "w:t": inText = true; if bold { paragraph += "<strong>" }; if italic { paragraph += "<em>" }; if struck { paragraph += "<s>" }
        case "w:tab" where depth.dropLast().last == "w:r": paragraph += " "
        case "w:br", "w:cr": paragraph += "<br/>"
        case "w:hyperlink": link = links[a["r:id"] ?? ""]; if let link { paragraph += "<a href=\"\(link.escapedForHTML)\">" }
        case "w:tbl": closeLists(to: 0); out += "<table>\n"
        case "w:tr": out += "<tr>"
        case "w:tc": out += "<td>"
        default: break
        }
    }
    func parser(_ parser: XMLParser, foundCharacters text: String) { if inText { paragraph += text.escapedForHTML } }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        depth.removeLast()
        switch name {
        case "w:t": inText = false; if struck { paragraph += "</s>" }; if italic { paragraph += "</em>" }; if bold { paragraph += "</strong>" }
        case "w:hyperlink": if link != nil { paragraph += "</a>" }; link = nil
        case "w:p":
            if let listID, !paragraph.isEmpty {
                let format = formats["\(abstractOf[listID] ?? "")/\(listLevel)"] ?? "bullet", tag = format == "bullet" ? "ul" : "ol"
                if lists.count > listLevel + 1 { closeLists(to: listLevel + 1) }
                if lists.count == listLevel + 1 { if lists.last == tag { out += "</li>\n<li>" } else { closeLists(to: listLevel); out += "<\(tag)><li>"; lists.append(tag) } }
                while lists.count < listLevel + 1 { out += "<\(tag)><li>"; lists.append(tag) }
                out += paragraph
            } else {
                closeLists(to: 0)
                if let h = heading[style], !paragraph.isEmpty { out += "<h\(h)>\(paragraph)</h\(h)>\n" } else if !paragraph.isEmpty { out += "<p>\(paragraph)</p>\n" }
            }
        case "w:tc": closeLists(to: 0); out += "</td>"
        case "w:tr": out += "</tr>\n"
        case "w:tbl": out += "</table>\n"
        default: break
        }
    }
}
