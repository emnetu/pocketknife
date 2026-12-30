import AVFoundation
import Foundation
import PDFKit
import Registry
import Vision

/// What someone very likely wants done with a file that just arrived. Worked out from the file by plain rules on this Mac, so nothing is sent anywhere and no AI is asked.
/// It only sets up a tool. Nothing happens to a file until someone clicks.
public struct NextStep: Identifiable, Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable { case shrink, searchable, picture, video, sound, unzip }
    public let kind: Kind, files: [URL], title: String, why: String, tool: String, settings: SettingValues
    /// The title already says exactly what comes out, so there's nothing left to choose once the tool opens.
    public let startsAtOnce: Bool
    /// One for each file. They stay the same when a file is renamed.
    public let marks: [String]
    public let date: Date
    public var id: String { kind.rawValue + marks.joined(separator: ",") }
    public var name: String { files.count == 1 ? files[0].lastPathComponent : FileKind(url: files[0]).counted(files.count) }
}

public enum NextSteps {
    public struct Arrival: Sendable, Equatable {
        public let url: URL, date: Date, isRecording: Bool
        public init(url: URL, date: Date, isRecording: Bool = false) { self.url = url; self.date = date; self.isRecording = isRecording }
    }

    /// Slack takes files up to 1 GB on every plan. https://slack.com/help/articles/201330736 (read 30 December 2026)
    static let slack = 1_000.0
    /// The tools a card can open. Once one of them has run on a file, that file needs no card.
    public static let tools: Set<String> = ["compress-video", "convert-images", "convert-video", "convert-audio", "unzip", "searchable-pdf"]
    /// Below this a recording sends easily enough as it is.
    static let huge: Int64 = 250_000_000
    /// Older than a week isn't "just arrived". Things that arrive within ten minutes of each other came together.
    static let recent = 7 * 86_400.0, together = 600.0, most = 60, papers = 6

    /// At most one of each kind, newest first. `done` holds the marks of files someone has already dealt with or waved away.
    public static func look(_ arrivals: [Arrival], done: Set<String> = [], now: Date = .now) async -> [NextStep] {
        let fresh = arrivals.filter { now.timeIntervalSince($0.date) < recent }.sorted { $0.date > $1.date }.prefix(most)
        var names: [URL: [String]] = [:], here: [(at: Arrival, fact: Fact)] = []
        for one in fresh {
            guard let fact = Fact(one.url), !done.contains(fact.mark), now.timeIntervalSince(fact.modified) > 5 else { continue }
            let folder = one.url.deletingLastPathComponent()
            if names[folder] == nil { names[folder] = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] }
            if !isDone(one.url, names[folder]!) { here.append((one, fact)) }
        }
        var steps: [NextStep] = []
        func add(_ kind: NextStep.Kind, _ some: [(at: Arrival, fact: Fact)], _ title: String, _ why: String, _ tool: String, _ settings: SettingValues = [:], now: Bool = true) {
            steps.append(.init(kind: kind, files: some.map(\.at.url), title: title, why: why, tool: tool, settings: settings, startsAtOnce: now, marks: some.map(\.fact.mark), date: some[0].at.date))
        }

        if let film = here.first(where: { $0.at.isRecording && FileKind(url: $0.at.url) == .video && $0.fact.size >= huge }) {
            let size = film.fact.size.formatted(.byteCount(style: .file))
            // Only a file Slack would turn down is said to be for Slack.
            if film.fact.size >= Int64(slack * 1_000_000) { add(.shrink, [film], "Shrink for Slack", "\(size), Slack stops at 1 GB", "compress-video", ["target": .number(slack)], now: false) }
            else { add(.shrink, [film], "Shrink to Send", "\(size), slow to send", "compress-video", now: false) }
        }

        let pictures = here.filter { ["heic", "heif", "webp", "avif"].contains($0.at.url.pathExtension.lowercased()) }
        if let first = pictures.first {
            // JPEG has no see-through parts, so a picture that uses them becomes a PNG.
            let kind = first.at.url.pathExtension.lowercased(), format = isClear(first.at.url) ? Format.png : .jpeg
            let set = pictures.filter { $0.at.url.pathExtension.lowercased() == kind && first.at.date.timeIntervalSince($0.at.date) < together && (isClear($0.at.url) ? Format.png : .jpeg) == format }
            let from = kind == "heif" ? "HEIC" : kind == "webp" ? "WebP" : kind.uppercased()
            add(.picture, set, set.count == 1 ? "Make \(format.title)" : "Make \(set.count) \(format.title)s", "\(from) doesn’t open everywhere", "convert-images", ["format": .text(format.rawValue)])
        }

        for (kind, endings, format, tool) in [(NextStep.Kind.video, ["mkv", "webm", "avi", "wmv", "flv", "ogv"], Format.mp4, "convert-video"), (.sound, ["ogg", "oga", "opus", "wma"], .mp3, "convert-audio")] {
            for one in here where endings.contains(one.at.url.pathExtension.lowercased()) {
                // The system is asked, because what it can play changes from one macOS to the next.
                guard await !plays(one.at.url) else { continue }
                add(kind, [one], "Make \(format.title)", "This Mac can’t play \(one.at.url.pathExtension.uppercased())", tool, ["format": .text(format.rawValue)]); break
            }
        }

        if let zip = here.first(where: { FileKind(url: $0.at.url) == .archive && !isUnpacked($0.at.url, names[$0.at.url.deletingLastPathComponent()] ?? []) }) {
            let count = zip.at.url.pathExtension.lowercased() == "zip" ? Unpacked.entries(of: zip.at.url.path)?.count ?? 0 : 0
            add(.unzip, [zip], "Unzip", count > 0 ? "\(count) file\(count == 1 ? "" : "s") inside" : "Not opened yet", "unzip")
        }

        for one in here.filter({ FileKind(url: $0.at.url) == .pdf }).prefix(papers) {
            guard !Task.isCancelled else { return [] }
            if Verdicts.shared.isScan(one.at.url, one.fact) { add(.searchable, [one], "Make Searchable", "A scan, can’t be searched", "searchable-pdf"); break }
        }
        return steps.sorted { $0.date > $1.date }
    }

    /// The mark a file is remembered by. It holds no name, and survives a rename.
    public static func mark(_ url: URL) -> String? { Fact(url)?.mark }

    struct Fact {
        let mark: String, size: Int64, modified: Date
        /// Nil for anything that isn't an ordinary file here. A file that's only in iCloud would have to be downloaded to be looked at, so it isn't.
        init?(_ url: URL) {
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0, info.st_flags & UInt32(SF_DATALESS) == 0 else { return nil }
            mark = "\(info.st_dev).\(info.st_ino).\(info.st_birthtimespec.tv_sec)"; size = Int64(info.st_size)
            modified = Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec))
        }
    }

    /// Whether a tool has already been here: "Lease searchable.pdf" beside "Lease.pdf", or "Beach.jpg" beside "Beach.heic".
    private static func isDone(_ url: URL, _ names: [String]) -> Bool {
        let own = url.lastPathComponent, stem = url.deletingPathExtension().lastPathComponent, kind = FileKind(url: url)
        guard kind != .archive else { return false }
        let made = ["", " smaller", " searchable"].map { (stem + $0).lowercased() }
        return names.contains { name in
            guard name != own else { return false }
            let other = name as NSString
            return made.contains(other.deletingPathExtension.lowercased()) && FileKind(fileExtension: other.pathExtension) == kind
        }
    }

    /// Whether what's inside is lying beside it, going by names alone. A wrong yes only means nothing is suggested.
    private static func isUnpacked(_ url: URL, _ names: [String]) -> Bool {
        var stem = url.deletingPathExtension().lastPathComponent
        if stem.lowercased().hasSuffix(".tar") { stem = String(stem.dropLast(4)) }
        let others = Set(names.map { $0.lowercased() }), low = stem.lowercased()
        if others.contains(low) || others.contains(where: { ($0 as NSString).deletingPathExtension == low && $0 != url.lastPathComponent.lowercased() }) { return true }
        guard url.pathExtension.lowercased() == "zip", let entries = Unpacked.entries(of: url.path), !entries.isEmpty else { return false }
        return Set(entries.compactMap { $0.name.split(separator: "/").first?.lowercased() }).isSubset(of: others)
    }

    private static func isClear(_ url: URL) -> Bool {
        guard ["webp", "avif"].contains(url.pathExtension.lowercased()), let source = CGImageSourceCreateWithURL(url as CFURL, nil), let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return false }
        return info[kCGImagePropertyHasAlpha] as? Bool ?? false
    }
    private static func plays(_ url: URL) async -> Bool { (try? await AVURLAsset(url: url).load(.isPlayable)) ?? false }
}

/// Reading a page takes a moment, so each PDF is read once for as long as it stays the same.
private final class Verdicts: @unchecked Sendable {
    static let shared = Verdicts()
    private let lock = NSLock()
    private var known: [String: Bool] = [:]

    func isScan(_ url: URL, _ fact: NextSteps.Fact) -> Bool {
        let key = "\(fact.mark) \(fact.size) \(fact.modified.timeIntervalSince1970)"
        if let known = lock.withLock({ known[key] }) { return known }
        let answer = Self.read(url)
        lock.withLock { known[key] = answer }
        return answer
    }
    /// No text in its first pages, but words to be seen on one of them. An album of photos has neither.
    private static func read(_ url: URL) -> Bool {
        guard let document = PDFDocument(url: url), !document.isLocked, document.pageCount > 0 else { return false }
        let pages = (0..<min(3, document.pageCount)).compactMap(document.page(at:))
        guard pages.allSatisfy(Scans.isScan) else { return false }
        return pages.contains { page in
            autoreleasepool {
                let request = VNRecognizeTextRequest(); request.recognitionLevel = .fast; request.usesLanguageCorrection = false
                guard let picture = try? PDFs.picture(of: page, dpi: 110), (try? Reader.perform(request, on: picture)) != nil else { return false }
                let words = (request.results ?? []).compactMap { $0.topCandidates(1).first }.filter { $0.confidence > 0.4 }.flatMap { $0.string.split(separator: " ") }.filter { $0.count > 2 }
                return words.count >= 8
            }
        }
    }
}
