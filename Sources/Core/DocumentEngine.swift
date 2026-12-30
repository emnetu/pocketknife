import AppKit
import Foundation
import PDFKit
import Registry
import WebKit

/// Word, rich text, Markdown, HTML and plain text, into each other and into PDF.
/// macOS reads the files. Nothing is fetched from the network, even when a page asks for it.
struct ConvertDocuments: Engine {
    func run(_ work: Work) async throws -> [Made] {
        let format = work.format ?? .pdf
        return try await work.each { input, _ in
            let out = work.scratch(format.fileExtension), folder = work.workspace.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try await Documents.convert(input, to: format, at: out, scratch: folder)
            return out
        }
    }
}

/// PowerPoint and Excel, as Quick Look draws them.
struct OfficeToPDF: Engine {
    func run(_ work: Work) async throws -> [Made] {
        try await work.each { input, progress in
            let out = work.scratch("pdf"), folder = work.workspace.appendingPathComponent(UUID().uuidString, isDirectory: true), name = input.lastPathComponent
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard let page = try await Documents.preview(input, in: folder) else { throw Problem("“\(name)” can't be opened. It may be damaged or protected with a password.") }
            let html = try String(decoding: Data(contentsOf: page), as: UTF8.self)
            if html.contains("class=\"slide\"") { try await Paper.slides(page, to: out); return out }
            // A workbook with several sheets is a page of tabs, each pointing at a sheet.
            let tab = try NSRegularExpression(pattern: #"<div class="TabHeader">(.*?)</div><a href="([^"/]+)">"#, options: .dotMatchesLineSeparators)
            let tabs = tab.matches(in: html, range: NSRange(html.startIndex..., in: html)).compactMap { m -> (String, URL)? in
                guard let title = Range(m.range(at: 1), in: html), let file = Range(m.range(at: 2), in: html) else { return nil }
                return (String(html[title]).unescapedFromHTML, page.deletingLastPathComponent().appendingPathComponent(String(html[file])))
            }
            guard html.contains("<table") || !tabs.isEmpty else { throw Problem("“\(name)” has nothing this app can turn into a PDF.") }
            if tabs.isEmpty { try await Paper.sheet(page, title: nil, to: out); return out }
            let result = PDFDocument()
            for (i, (title, file)) in tabs.enumerated() {
                try Task.checkCancellation()
                guard let text = try? Data(contentsOf: file), text.range(of: Data("<td".utf8)) != nil else { continue }
                let one = work.scratch("pdf")
                try await Paper.sheet(file, title: title, to: one)
                let part = try PDFs.open(one, name: name)
                for p in 0..<part.pageCount { if let sheet = part.page(at: p)?.copy() as? PDFPage { result.insert(sheet, at: result.pageCount) } }
                progress(Double(i + 1) / Double(tabs.count))
            }
            guard result.pageCount > 0 else { throw Problem("Every sheet in “\(name)” is empty.") }
            try PDFs.save(result, to: out)
            return out
        }
    }
}

enum Documents {
    enum Source { case word, rich, markdown, html, text }
    static func source(_ url: URL) -> Source {
        switch url.pathExtension.lowercased() {
        case "doc", "docx": .word
        case "md", "markdown": .markdown
        case "html", "htm": .html
        case "txt": .text
        default: .rich
        }
    }

    static func convert(_ input: URL, to format: Format, at out: URL, scratch: URL) async throws {
        let kind = source(input), name = input.lastPathComponent
        // macOS reads a damaged Word file as if it were text and saves the gibberish, so look at how it starts.
        let start = try FileHandle(forReadingFrom: input).read(upToCount: 4) ?? Data()
        if ["docx", "odt"].contains(input.pathExtension.lowercased()), start.prefix(2) != Data("PK".utf8) { throw unreadable(input) }
        switch format {
        case .pdf:
            switch kind {
            case .word, .rich:
                // Quick Look keeps pictures, sizes and margins that the plain converter drops.
                if let page = try await preview(input, in: scratch) { try await Paper.print(page, reading: page.deletingLastPathComponent(), to: out, previewFont: await Word.defaultFont(input)) }
                else { let page = scratch.appendingPathComponent("page.html"); try await textutil(input, "html", page); try await Paper.print(page, reading: scratch, to: out) }
            case .html: try await Paper.print(input, reading: input.deletingLastPathComponent(), to: out)
            case .markdown, .text:
                // Beside nothing: pictures a Markdown file points at are read from its own folder.
                let html = kind == .markdown ? Markdown.html(try text(input)) : "<pre>\(try text(input).escapedForHTML)</pre>"
                try await Paper.print(html: styled(html), base: input.deletingLastPathComponent(), scratch: scratch, to: out)
            }
        case .markdown:
            switch kind {
            case .text, .markdown: try Data(text(input).utf8).write(to: out)
            case .html: try Data(Markdown.from(html: text(input), name: name).utf8).write(to: out)
            case .word where input.pathExtension.lowercased() == "docx": try Data(Markdown.from(html: await Word.html(input), name: name).utf8).write(to: out)
            default:
                let page = scratch.appendingPathComponent("page.html")
                try await textutil(input, "html", page)
                try Data(Markdown.from(html: text(page), name: name).utf8).write(to: out)
            }
        case .html:
            switch kind {
            case .markdown: try Data(styled(Markdown.html(text(input))).utf8).write(to: out)
            case .word where input.pathExtension.lowercased() == "docx": try Data(styled(await Word.html(input)).utf8).write(to: out)
            default: try await textutil(input, "html", out)
            }
        case .txt, .docx, .rtf:
            var from = input
            if kind == .markdown {
                from = scratch.appendingPathComponent("page.html")
                try Data(styled(Markdown.html(text(input))).utf8).write(to: from)
            }
            try await textutil(from, format.rawValue, out)
        default: throw Problem("Documents can't be converted to \(format.title).")
        }
    }

    static func text(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        if let text = String(data: data, encoding: .utf8) { return text }
        var text: NSString?
        NSString.stringEncoding(for: data, encodingOptions: nil, convertedString: &text, usedLossyConversion: nil)
        guard let text else { throw Problem("“\(url.lastPathComponent)” isn't a text file this app can read.") }
        return text as String
    }

    private static func textutil(_ input: URL, _ format: String, _ out: URL) async throws {
        do { try await Helper.run(URL(fileURLWithPath: "/usr/bin/textutil"), ["-convert", format, "-noload", "-nostore", "-encoding", "UTF-8", "-output", out.path, input.path]) }
        catch is HelperFailed { throw unreadable(input) }
        // It reports success even when it couldn't read the file.
        guard FileManager.default.fileExists(atPath: out.path) else { throw unreadable(input) }
    }
    private static func unreadable(_ url: URL) -> Problem { Problem("“\(url.lastPathComponent)” can't be opened. It may be damaged or protected with a password.") }

    static func preview(_ input: URL, in scratch: URL) async throws -> URL? {
        // It names its folder after the file, so give it a plain copy to work from.
        let copy = scratch.appendingPathComponent("document").appendingPathExtension(input.pathExtension)
        try FileManager.default.copyItem(at: input, to: copy)
        do { try await Helper.run(URL(fileURLWithPath: "/usr/bin/qlmanage"), ["-p", "-o", scratch.path, copy.path], limit: 60) } catch is HelperFailed { return nil }
        let page = scratch.appendingPathComponent("\(copy.lastPathComponent).qlpreview/Preview.html")
        return FileManager.default.fileExists(atPath: page.path) ? page : nil
    }

    static func styled(_ body: String) -> String {
        """
        <!doctype html><html><head><meta charset="utf-8"><style>
        body{font:15px/1.55 -apple-system,"Helvetica Neue",sans-serif;color:#1c2022;max-width:44em;margin:0 auto}
        h1,h2,h3,h4{line-height:1.25;margin:1.5em 0 .5em;break-after:avoid}h1{font-size:1.9em;margin-top:0}h2{font-size:1.4em}h3{font-size:1.15em}
        pre,code{font-family:ui-monospace,Menlo,monospace;font-size:.9em}pre{white-space:pre-wrap;overflow-wrap:anywhere}
        table{border-collapse:collapse}td,th{border:1px solid #b9c0c3;padding:.35em .7em;text-align:left;vertical-align:top}td p,li p{margin:0}
        blockquote{margin:0;padding-left:1em;color:#525b5f;border-left:3px solid #cdd3d6}img{max-width:100%}tr,img{break-inside:avoid}
        </style></head><body>\(body)</body></html>
        """
    }
}

extension String {
    var unescapedFromHTML: String { [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")].reduce(self) { $0.replacingOccurrences(of: $1.0, with: $1.1) } }
    var escapedForHTML: String { replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;") }
}

/// Lays a web page out on sheets of paper, with scripts off and the network blocked.
@MainActor final class Paper: NSObject, WKNavigationDelegate {
    private let web: WKWebView, window: NSWindow, online: Bool
    private var loaded: CheckedContinuation<Void, Error>?, printed: CheckedContinuation<Bool, Never>?

    /// Without rules it's a web page, which may use the network and run its own scripts, and remembers nothing afterwards.
    private init(_ rules: WKContentRuleList?) {
        let setup = WKWebViewConfiguration()
        setup.defaultWebpagePreferences.allowsContentJavaScript = rules == nil
        setup.websiteDataStore = .nonPersistent()
        if let rules { setup.userContentController.add(rules) } else { setup.preferences.shouldPrintBackgrounds = true; setup.mediaTypesRequiringUserActionForPlayback = .all }
        online = rules == nil
        web = WKWebView(frame: rules == nil ? .init(x: 0, y: 0, width: 1100, height: 1400) : .init(x: 0, y: 0, width: 612, height: 792), configuration: setup)
        window = NSWindow(contentRect: web.frame, styleMask: .borderless, backing: .buffered, defer: true)
        super.init()
        window.isReleasedWhenClosed = false; window.contentView = web; web.navigationDelegate = self
    }

    static func print(html: String, base: URL, scratch: URL, to out: URL) async throws {
        // The page has to be a file for its pictures to load, so it goes in our folder and points back at theirs.
        let page = scratch.appendingPathComponent("page.html")
        let link = "<base href=\"\(base.absoluteString.escapedForHTML)\">"
        try Data(html.replacingOccurrences(of: "<head>", with: "<head>" + link).utf8).write(to: page)
        try await print(page, reading: URL(fileURLWithPath: "/"), to: out)
    }

    static func print(_ page: URL, reading folder: URL, to out: URL, previewFont: String? = nil) async throws {
        let paper = try await open(page, reading: folder)
        var margins = NSEdgeInsets(top: 56, left: 60, bottom: 56, right: 60), sheet = CGSize(width: 595, height: 842)
        if Locale.current.measurementSystem == .us { sheet = CGSize(width: 612, height: 792) }
        if let previewFont {
            // WebKit prints at four fifths, but this page is already in real points, hence the zoom.
            // Quick Look draws one long sheet with the document's margins as padding. Move them onto the real pages.
            let found = try? await paper.web.evaluateJavaScript("""
            (() => { document.body.style.fontFamily = \(quoted(previewFont)); const d = [...document.querySelectorAll('body>div')].filter(e => parseFloat(getComputedStyle(e).paddingLeft) > 0); if (!d.length) return null;
              const s = getComputedStyle(d[0]), n = x => parseFloat(s[x]) || 0, r = [n('width') + n('paddingLeft') + n('paddingRight'), n('paddingTop'), n('paddingLeft'), n('paddingBottom'), n('paddingRight')];
              d.forEach((e, i) => { e.style.cssText += ';padding:0!important;width:auto!important;min-height:0!important;overflow:visible!important;' + (i ? 'break-before:page' : '') }); document.body.style.zoom = 1.25; return r })()
            """) as? [Double]
            if let f = found, f.count == 5, f[0] > 200, f[0] < 2000 {
                sheet = f[0] < 604 && f[0] > 580 ? CGSize(width: 595, height: 842) : abs(f[0] - 612) < 8 ? CGSize(width: 612, height: 792) : CGSize(width: f[0], height: f[0] * (f[0] > 700 ? 0.7727 : 1.2941))
                margins = NSEdgeInsets(top: max(18, f[1]), left: f[2], bottom: max(18, f[3]), right: f[4])
            }
        }
        try await paper.save(sheet, margins, to: out)
    }

    private static func open(_ page: URL, reading folder: URL? = nil) async throws -> Paper {
        let allowed = ["file", "data", "about"].map { #",{"trigger":{"url-filter":"^\#($0):"},"action":{"type":"ignore-previous-rules"}}"# }.joined()
        let block = #"[{"trigger":{"url-filter":".*"},"action":{"type":"block"}}"# + allowed + "]"
        guard let rules = try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "offline", encodedContentRuleList: block) else { throw Problem("The page couldn't be laid out.") }
        let paper = Paper(rules)
        try await withCheckedThrowingContinuation { paper.loaded = $0; paper.web.loadFileURL(page, allowingReadAccessTo: folder ?? page.deletingLastPathComponent()) }
        return paper
    }

    private func save(_ sheet: CGSize, _ margins: NSEdgeInsets, to out: URL) async throws {
        let info = NSPrintInfo()
        info.paperSize = sheet
        info.topMargin = margins.top; info.leftMargin = margins.left; info.bottomMargin = margins.bottom; info.rightMargin = margins.right
        info.horizontalPagination = .fit; info.verticalPagination = .automatic; info.isHorizontallyCentered = false; info.isVerticallyCentered = false
        info.jobDisposition = .save; info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = out
        let job = web.printOperation(with: info)
        job.showsPrintPanel = false; job.showsProgressPanel = false
        job.view?.frame = CGRect(origin: .zero, size: sheet)
        let done = await withCheckedContinuation { printed = $0; job.runModal(for: window, delegate: self, didRun: #selector(ran(_:success:context:)), contextInfo: nil) }
        guard done, FileManager.default.fileExists(atPath: out.path) else { throw Problem("The PDF couldn't be written.") }
    }

    /// Visits a page, waits for its pictures, and returns its title.
    static func visit(_ address: URL, long: Bool, to out: URL) async throws -> String {
        let paper = Paper(nil)
        defer { paper.web.stopLoading() }
        let late = Task { try await Task.sleep(for: .seconds(45)); paper.finish(Problem("The page took too long to open.")) }
        do { try await withTaskCancellationHandler { try await withCheckedThrowingContinuation { paper.loaded = $0; paper.web.load(URLRequest(url: address)) } } onCancel: { Task { @MainActor in paper.finish(CancellationError()) } } }
        catch let error as Problem { throw error } catch is CancellationError { throw CancellationError() } catch { throw Problem("The page couldn't be opened. \(error.localizedDescription)") }
        late.cancel()
        // Pictures further down often load only once they've been scrolled to.
        let tall = try await paper.web.callAsyncJavaScript("""
            const wait = ms => new Promise(r => setTimeout(r, ms));
            for (let y = 0, n = 0; y < document.documentElement.scrollHeight && n < 40; y += innerHeight, n++) { scrollTo(0, y); await wait(60) }
            scrollTo(0, 0);
            await Promise.race([Promise.all([...document.images].filter(i => !i.complete).map(i => new Promise(r => { i.onload = i.onerror = r }))), wait(6000)]);
            await wait(200);
            return document.documentElement.scrollHeight
            """, contentWorld: .defaultClient) as? Double ?? 0
        try Task.checkCancellation()
        // One page can't be taller than 200 inches, so anything longer goes onto ordinary ones.
        if long, tall > 0, tall <= 14_000 {
            let one = WKPDFConfiguration(); one.rect = CGRect(x: 0, y: 0, width: paper.web.frame.width, height: tall)
            try await paper.web.pdf(configuration: one).write(to: out)
        } else {
            let us = Locale.current.measurementSystem == .us
            try await paper.save(us ? CGSize(width: 612, height: 792) : CGSize(width: 595, height: 842), NSEdgeInsets(top: 36, left: 36, bottom: 36, right: 36), to: out)
        }
        return paper.web.title ?? ""
    }

    /// Each slide on a page of its own size, with its colours, straight from Quick Look's drawing.
    static func slides(_ page: URL, to out: URL) async throws {
        let paper = try await open(page)
        let found = try await paper.web.evaluateJavaScript("""
        (() => { const css = document.createElement('style'); css.textContent = 'body{margin:0!important;background:#fff!important}div.slide{margin:0!important;box-shadow:none!important;-webkit-box-shadow:none!important}div.loading-slide{display:none!important}'; document.head.appendChild(css);
          return [...document.querySelectorAll('div.slide')].map(e => { const r = e.getBoundingClientRect(); return [r.left + scrollX, r.top + scrollY, r.width, r.height] }) })()
        """) as? [[Double]] ?? []
        guard let last = found.last, found.allSatisfy({ $0.count == 4 && $0[2] > 10 && $0[3] > 10 }) else { throw Problem("No slides could be read.") }
        // Tall enough to hold every slide, because only what fits is drawn.
        paper.web.setFrameSize(CGSize(width: found.map { $0[0] + $0[2] }.max() ?? 960, height: min(16_000, last[1] + last[3])))
        let result = PDFDocument()
        for place in found {
            try Task.checkCancellation()
            let one = WKPDFConfiguration(); one.rect = CGRect(x: place[0], y: place[1], width: place[2], height: place[3])
            guard let document = PDFDocument(data: try await paper.web.pdf(configuration: one)), let sheet = document.page(at: 0)?.copy() as? PDFPage else { throw Problem("Slide \(result.pageCount + 1) couldn't be drawn.") }
            result.insert(sheet, at: result.pageCount)
        }
        try PDFs.save(result, to: out)
    }

    /// One worksheet. The paper turns or grows to suit a wide one, so the words stay big enough to read.
    static func sheet(_ page: URL, title: String?, to out: URL) async throws {
        let paper = try await open(page)
        let heading = title.map { "const h = document.createElement('div'); h.textContent = \(quoted($0)); h.style.cssText = 'font:bold 15px Helvetica;margin:0 0 10px'; document.body.prepend(h);" } ?? ""
        let width = try await paper.web.evaluateJavaScript("""
        (() => { const css = document.createElement('style'); css.textContent = 'body{margin:0!important}*{-webkit-print-color-adjust:exact}.showGridlines td{border:0.5px solid #d2d2df}tr{break-inside:avoid}'; document.head.appendChild(css); \(heading)
          const w = Math.max(...[...document.querySelectorAll('table')].map(t => t.getBoundingClientRect().width), 0); document.body.style.zoom = 1.25; return w })()
        """) as? Double ?? 0
        let us = Locale.current.measurementSystem == .us, short = us ? 612.0 : 595.0, long = us ? 792.0 : 842.0, margin = 36.0
        let size = width <= short - margin * 2 ? CGSize(width: short, height: long) : width <= long - margin * 2 ? CGSize(width: long, height: short) : CGSize(width: width + margin * 2, height: (width + margin * 2) * short / long)
        try await paper.save(size, NSEdgeInsets(top: margin, left: margin, bottom: margin, right: margin), to: out)
    }

    /// Text made safe to put inside a script.
    private static func quoted(_ text: String) -> String { String(decoding: (try? JSONEncoder().encode(text)) ?? Data("\"\"".utf8), as: UTF8.self) }

    @objc private func ran(_ job: NSPrintOperation, success: Bool, context: UnsafeMutableRawPointer?) { printed?.resume(returning: success); printed = nil }
    private func finish(_ error: Error?) { if let error { loaded?.resume(throwing: error) } else { loaded?.resume() }; loaded = nil }
    func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) { finish(nil) }
    func webView(_ web: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard online else { return .allow }
        // A page on the web never gets to open a file on this Mac or another app.
        return ["http", "https", "about", "data", "blob"].contains(action.request.url?.scheme?.lowercased() ?? "") ? .allow : .cancel
    }
    func webView(_ web: WKWebView, decidePolicyFor answer: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        guard online, answer.isForMainFrame else { return .allow }
        if let code = (answer.response as? HTTPURLResponse)?.statusCode, code >= 400 { finish(Problem("The site answered with error \(code).")); return .cancel }
        if !answer.canShowMIMEType { finish(Problem("That address is a file, not a page.")); return .cancel }
        return .allow
    }
    func webView(_ web: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(error) }
    func webView(_ web: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(error) }
    func webViewWebContentProcessDidTerminate(_ web: WKWebView) { finish(Problem("The page couldn't be laid out.")) }
}
