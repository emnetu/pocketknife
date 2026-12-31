import Foundation
import PDFKit
import Registry
import WebKit

public enum WebAddress {
    /// Only ordinary web pages. "example.com" means the secure one.
    public static func read(_ typed: String) throws -> URL {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Problem("Type or paste an address first.") }
        let whole = text.contains("://") ? text : "https://" + text
        guard let url = URL(string: whole), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let host = url.host, host.contains(".") || host == "localhost", !text.contains(" ") else { throw Problem("That isn't a web address.") }
        return url
    }
}

/// A web page as a PDF. This one does use the internet: it visits the page the way a private browser window would.
public enum WebToPDF {
    public enum Shape: String, CaseIterable, Sendable { case pages, long }

    @MainActor public static func save(_ address: URL, as shape: Shape, in folder: URL) async throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let space = try Placer.workspace(near: folder)
        defer { try? FileManager.default.removeItem(at: space) }
        let out = space.appendingPathComponent("page.pdf")
        let title = try await Paper.visit(address, long: shape == .long, to: out)
        guard let made = PDFDocument(url: out), made.pageCount > 0 else { throw Problem("The page couldn't be saved.") }
        return try Placer.place(out, in: folder, name: Placer.safe(title, or: address.host ?? "Web page"), extension: "pdf")
    }
}

extension Placer {
    /// A name made from words that came from somewhere else.
    static func safe(_ words: String, or other: String) -> String {
        var name = String(words.map { "/:\\\n\t\r".contains($0) ? "-" : $0 }.filter { !$0.unicodeScalars.contains { $0.value < 32 || $0.properties.generalCategory == .format } }).trimmingCharacters(in: .whitespaces)
        while name.hasPrefix(".") { name.removeFirst() }
        while name.utf8.count > 150 { name.removeLast() }
        name = name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? other : name
    }
}

/// Saves a video from the web. A direct link is fetched as it is. A page with a video in it needs yt-dlp.
public enum Download {
    /// The app's own copy of yt-dlp comes first, because it's the one the app can keep up to date. Then one the person installed.
    public static func helper() -> URL? { Downloader.own(Downloader.ytdlp)?.program ?? Downloader.installed.first { FileManager.default.isExecutableFile(atPath: $0.path) } }

    /// A newer yt-dlp, or a first one, is worth trying.
    public struct Want: LocalizedError, Equatable, Sendable {
        /// Whether there's a yt-dlp here already, when it's from, and what it said, for anyone who wants to know.
        public let hasOne: Bool, from: String?, said: String
        public var errorDescription: String? {
            guard hasOne else { return "That's a page, not a video file. Saving a video from a page takes yt-dlp, a free downloader." }
            return "The site didn't hand over this video. Sites change often, and the downloader on this Mac\(from.map { " is from \($0)" } ?? " may be out of date")."
        }
    }

    /// Settings people keep for yt-dlp could run other programs or save elsewhere, so they're left out. A link to a list means its first video.
    static let always = ["--ignore-config", "--no-playlist", "--playlist-items", "1", "--no-colors", "--match-filters", "!is_live"]
    static let surroundings = ["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "HOME": NSHomeDirectory(), "LANG": "en_US.UTF-8"]
    /// The app's own yt-dlp is told where the app's own Deno is.
    static func js(_ helper: URL) -> [String] {
        guard Downloader.own(Downloader.ytdlp)?.program == helper, let deno = Downloader.own(Downloader.deno)?.program else { return [] }
        return ["--js-runtimes", "deno:" + deno.path]
    }

    static func arguments(_ address: URL, soundOnly: Bool, size: Size? = nil, limit: Int = most, into space: URL) -> [String] {
        // Sound that's already in the right format is kept as it is, not converted from another one.
        // "res" is the shorter side. It only decides when the sizes couldn't be looked up, or the chosen one is gone by now.
        let exact = size.map { $0.hasSound ? "\($0.id)/" : "\($0.id)+ba[acodec^=mp4a]/\($0.id)+ba/\($0.id)/" } ?? ""
        let what = soundOnly ? ["-f", "ba[acodec^=mp4a]/ba[ext=m4a]/ba/b", "-x", "--audio-format", "m4a"] : ["-f", exact + "bv*+ba/b", "-S", "res:\(limit),ext:mp4:m4a", "--merge-output-format", "mp4/mkv"]
        // After "--" nothing counts as an option.
        return always + ["--no-mtime", "--newline", "--progress", "--progress-template", "download:PK %(progress._percent_str)s", "--ffmpeg-location", Helper.folder.path,
                         "-P", space.path, "-o", "%(title).150B.%(ext)s"] + what + ["--", address.absoluteString]
    }

    /// `limit` is the largest size wanted. `sizes` is what `sizes(_:)` found, if it was asked before. `converting` is called if the film has to be made playable first, and `progress` then starts again.
    public static func save(_ address: URL, soundOnly: Bool, limit: Int = most, sizes: [Size]? = nil, in folder: URL, helper: URL? = helper(), converting: @escaping @Sendable () -> Void = {}, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> Saved {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let space = try Placer.workspace(near: folder)
        defer { try? FileManager.default.removeItem(at: space) }
        guard let helper else { return Saved(url: try await direct(address, soundOnly: soundOnly, space, folder, progress)) }
        var known = sizes ?? []
        // If this fails, the download either works anyway or says why.
        if sizes == nil, !soundOnly { do { known = try await Self.sizes(address, helper: helper) } catch is HelperFailed {} }
        do {
            try await Helper.run(helper, js(helper) + arguments(address, soundOnly: soundOnly, size: pick(limit, from: known), limit: limit, into: space), environment: surroundings, folder: space) { line in
                if line.hasPrefix("PK "), let part = Double(line.dropFirst(3).trimmingCharacters(in: .whitespaces).dropLast()) { progress(part / 100) }
            }
        } catch let failed as HelperFailed {
            if let why = why(failed.message) { throw Problem(why) }
            let own = Downloader.own(Downloader.ytdlp), version = if let own, own.program == helper { own.version as String? } else { await Downloader.version(of: helper) }
            throw Want(hasOne: true, from: version.flatMap(Downloader.month), said: said(failed.message))
        }
        let made = try FileManager.default.contentsOfDirectory(at: space, includingPropertiesForKeys: [.fileSizeKey]).filter { !["part", "ytdl", "temp"].contains($0.pathExtension) }
        guard var file = made.max(by: { size($0) < size($1) }) else { throw Problem("Nothing was saved. Live videos can't be downloaded until they've ended.") }
        let name = Placer.safe(file.stem, or: "Video")
        guard !soundOnly, let media = try? await Media.read(file), media.video != nil else { return Saved(url: try Placer.place(file, in: folder, name: name, extension: file.pathExtension)) }
        var opens = await opens(file)
        if !opens {
            converting()
            if let better = try await playable(file, media, in: space, progress: progress) { file = better; opens = true }
        }
        // Read from the file itself, so it's never just what was hoped for.
        let lines = lines(media.width, media.height)
        return Saved(url: try Placer.place(file, in: folder, name: name, extension: file.pathExtension), lines: lines, missed: limit != most && lines != limit && !isFile(address) ? limit : nil, opens: opens)
    }
    static func size(_ url: URL) -> Int { (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0 }

    private static func last(_ message: String) -> String { message.split(separator: "\n").last { $0.hasPrefix("ERROR:") }.map(String.init) ?? "" }
    static func said(_ message: String) -> String { String(last(message).replacing(#/^ERROR:\s*(\[[^\]]+\]\s*)?/#, with: "").prefix(240)) }

    /// The reason in plain words, if it's one a newer yt-dlp wouldn't change.
    static func why(_ message: String) -> String? {
        let low = last(message).lowercased()
        if low.contains("unsupported url") { return "No video was found at that address." }
        // Sites also say this to a downloader they don't recognize.
        if low.contains("not a bot") { return nil }
        if low.contains("private") || low.contains("sign in") || low.contains("log in") || low.contains("login") { return "That video needs you to be signed in, so it can't be saved here." }
        if low.contains("drm") { return "That video is copy-protected, so it can't be saved." }
        if low.contains("resolve") || low.contains("timed out") || low.contains("connection") { return "The site couldn't be reached. Check the address and your connection." }
        return nil
    }

    private static func direct(_ address: URL, soundOnly: Bool, _ space: URL, _ folder: URL, _ progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let session = URLSession(configuration: .ephemeral), page = Want(hasOne: false, from: nil, said: "")
        defer { session.finishTasksAndInvalidate() }
        let (bytes, answer) = try await session.bytes(from: address)
        guard let http = answer as? HTTPURLResponse, http.statusCode == 200 else { bytes.task.cancel(); throw Problem("The site didn't hand over that file.") }
        let kind = answer.mimeType ?? "", named = FileKind(url: address)
        guard kind.hasPrefix("video/") || kind.hasPrefix("audio/") || (["application/octet-stream", "binary/octet-stream"].contains(kind) && [.video, .audio].contains(named)) else { bytes.task.cancel(); throw page }
        bytes.task.cancel()
        // Asked for again as a download, which goes straight to the disk however large it is.
        let raw = space.appendingPathComponent("raw." + (address.pathExtension.isEmpty ? answer.suggestedFilename.map { ($0 as NSString).pathExtension } ?? "mp4" : address.pathExtension))
        try await WebFile.save(address, to: raw, progress: progress)
        let media = try await Media.read(raw), name = Placer.safe(address.deletingPathExtension().lastPathComponent, or: "Video")
        guard soundOnly, media.video != nil else { return try Placer.place(raw, in: folder, name: name, extension: raw.pathExtension) }
        let sound = space.appendingPathComponent("sound.m4a")
        try await FFmpeg.run(["-i", FFmpeg.file(raw)] + media.sound(for: .m4a) + [FFmpeg.file(sound)])
        return try Placer.place(sound, in: folder, name: name, extension: "m4a")
    }
}
