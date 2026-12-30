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

/// Saves a video from the web. A direct link is fetched as it is. A page with a video in it needs yt-dlp, if the person has installed that.
public enum Download {
    /// Where people's own copy of yt-dlp usually is. The app doesn't come with one.
    public static func helper() -> URL? {
        ["/opt/homebrew/bin", "/usr/local/bin", URL.homeDirectory.path + "/.local/bin", "/opt/local/bin"].map { URL(fileURLWithPath: $0 + "/yt-dlp") }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    static func arguments(_ address: URL, soundOnly: Bool, into space: URL) -> [String] {
        // Settings people keep for yt-dlp could run other programs or save elsewhere, so they're left out. After "--" nothing counts as an option.
        ["--ignore-config", "--no-playlist", "--no-mtime", "--newline", "--progress", "--no-colors", "--progress-template", "download:PK %(progress._percent_str)s", "--match-filters", "!is_live", "--ffmpeg-location", Helper.folder.path,
         "-P", space.path, "-o", "%(title).150B.%(ext)s"] + (soundOnly ? ["-x", "--audio-format", "m4a"] : ["-S", "ext:mp4:m4a", "--merge-output-format", "mp4/mkv"]) + ["--", address.absoluteString]
    }

    public static func save(_ address: URL, soundOnly: Bool, in folder: URL, helper: URL? = helper(), progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let space = try Placer.workspace(near: folder)
        defer { try? FileManager.default.removeItem(at: space) }
        guard let helper else { return try await direct(address, soundOnly: soundOnly, space, folder, progress) }
        do {
            try await Helper.run(helper, arguments(address, soundOnly: soundOnly, into: space), environment: ["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "HOME": NSHomeDirectory(), "LANG": "en_US.UTF-8"], folder: space) { line in
                if line.hasPrefix("PK "), let part = Double(line.dropFirst(3).trimmingCharacters(in: .whitespaces).dropLast()) { progress(part / 100) }
            }
        } catch let failed as HelperFailed { throw Problem(why(failed.message)) }
        let made = try FileManager.default.contentsOfDirectory(at: space, includingPropertiesForKeys: [.fileSizeKey]).filter { !["part", "ytdl", "temp"].contains($0.pathExtension) }
        guard let file = made.max(by: { size($0) < size($1) }) else { throw Problem("Nothing was saved. Live videos can't be downloaded until they've ended.") }
        return try Placer.place(file, in: folder, name: Placer.safe(file.stem, or: "Video"), extension: file.pathExtension)
    }
    private static func size(_ url: URL) -> Int { (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0 }

    static func why(_ message: String) -> String {
        let line = message.split(separator: "\n").last { $0.hasPrefix("ERROR:") }.map(String.init) ?? "", low = line.lowercased()
        if low.contains("unsupported url") { return "No video was found at that address." }
        if low.contains("private") || low.contains("sign in") || low.contains("log in") || low.contains("login") { return "That video needs you to be signed in, so it can't be saved here." }
        if low.contains("drm") { return "That video is copy-protected, so it can't be saved." }
        if low.contains("resolve") || low.contains("timed out") || low.contains("connection") { return "The site couldn't be reached. Check the address and your connection." }
        let said = line.replacing(#/^ERROR:\s*(\[[^\]]+\]\s*)?/#, with: "")
        return (said.isEmpty ? "The video couldn't be saved." : "yt-dlp said: \(said.prefix(240))") + " Updating yt-dlp often helps, because sites change."
    }

    private static func direct(_ address: URL, soundOnly: Bool, _ space: URL, _ folder: URL, _ progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let session = URLSession(configuration: .ephemeral), page = Problem("That's a page, not a video file. To save videos from pages, install yt-dlp first.")
        defer { session.finishTasksAndInvalidate() }
        let (bytes, answer) = try await session.bytes(from: address)
        guard let http = answer as? HTTPURLResponse, http.statusCode == 200 else { bytes.task.cancel(); throw Problem("The site didn't hand over that file.") }
        let kind = answer.mimeType ?? "", named = FileKind(url: address)
        guard kind.hasPrefix("video/") || kind.hasPrefix("audio/") || (["application/octet-stream", "binary/octet-stream"].contains(kind) && [.video, .audio].contains(named)) else { bytes.task.cancel(); throw page }
        bytes.task.cancel()
        // Asked for again as a download, which goes straight to the disk however large it is.
        let raw = space.appendingPathComponent("raw." + (address.pathExtension.isEmpty ? answer.suggestedFilename.map { ($0 as NSString).pathExtension } ?? "mp4" : address.pathExtension)), holder = Holder()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                let task = session.downloadTask(with: address) { file, answer, error in
                    guard let file, (answer as? HTTPURLResponse)?.statusCode == 200 else { done.resume(throwing: error.map { ($0 as? URLError)?.code == .cancelled ? CancellationError() : $0 } ?? Problem("The download stopped early.")); return }
                    done.resume(with: Result { try FileManager.default.moveItem(at: file, to: raw) })
                }
                holder.watch = task.progress.observe(\.fractionCompleted) { now, _ in progress(now.fractionCompleted) }
                holder.task = task; task.resume()
                if Task.isCancelled { task.cancel() }
            }
        } onCancel: { holder.task?.cancel() }
        let media = try await Media.read(raw), name = Placer.safe(address.deletingPathExtension().lastPathComponent, or: "Video")
        guard soundOnly, media.video != nil else { return try Placer.place(raw, in: folder, name: name, extension: raw.pathExtension) }
        let sound = space.appendingPathComponent("sound.m4a")
        try await FFmpeg.run(["-i", FFmpeg.file(raw)] + media.sound(for: .m4a) + [FFmpeg.file(sound)])
        return try Placer.place(sound, in: folder, name: name, extension: "m4a")
    }
    private final class Holder: @unchecked Sendable { var task: URLSessionDownloadTask?, watch: NSKeyValueObservation? }
}
