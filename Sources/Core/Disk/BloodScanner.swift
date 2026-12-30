import Foundation

/// Runs the `pkscan` helper and reads its JSON lines.
public struct BloodScanner: DiskScanner {
    let program: URL
    public init(program: URL) { self.program = program }

    public func scan(_ folders: [URL], _ options: ScanOptions) -> AsyncThrowingStream<DiskEvent, Error> {
        run(["scan", "--min-file", String(options.smallestFile), "--min-folder", String(options.smallestFolder)], folders, options)
    }
    public func copies(in folders: [URL], _ options: ScanOptions) -> AsyncThrowingStream<DiskEvent, Error> {
        run(["dupes", "--min-file", String(max(1, options.smallestFile))], folders, options)
    }

    private func run(_ start: [String], _ folders: [URL], _ options: ScanOptions) -> AsyncThrowingStream<DiskEvent, Error> {
        var arguments = start
        for path in options.exclude { arguments += ["--exclude", path] }
        if options.skipHidden { arguments.append("--skip-hidden") }
        arguments += ["--"] + folders.map { $0.path }
        let all = arguments
        return AsyncThrowingStream { stream in
            let task = Task {
                do {
                    try await Helper.run(program, all) { line in if let event = Self.event(line) { stream.yield(event) } }
                    stream.finish()
                } catch let failure as HelperFailed { stream.finish(throwing: Problem("The scan stopped early (\(failure.status)). Try again.")) }
                catch { stream.finish(throwing: error) }
            }
            stream.onTermination = { _ in task.cancel() }
        }
    }

    private struct Line: Decodable {
        var t: String
        var p: String?, why: String?, name: String?
        var s: Int64?, d: Int64?, m: Int64?, a: Int64?, l: Int?, c: Int?, n: Int?
        var free: Int64?, family: UInt64?
        var files: Count?, folders: Int?, skipped: Int?, cloud: Int?
        /// `files` is a number on progress lines and a list on copies lines.
        enum Count: Decodable {
            case number(Int), list([Line])
            init(from decoder: Decoder) throws {
                let box = try decoder.singleValueContainer()
                if let n = try? box.decode(Int.self) { self = .number(n) } else { self = .list(try box.decode([Line].self)) }
            }
            var number: Int { if case .number(let n) = self { n } else { 0 } }
        }
        enum CodingKeys: String, CodingKey { case t, p, why, name, s, d, m, a, l, c, n, free, family, files, folders, skipped, cloud }
        init(from decoder: Decoder) throws {
            let box = try decoder.container(keyedBy: CodingKeys.self)
            t = try box.decodeIfPresent(String.self, forKey: .t) ?? ""
            p = try box.decodeIfPresent(String.self, forKey: .p); why = try box.decodeIfPresent(String.self, forKey: .why); name = try box.decodeIfPresent(String.self, forKey: .name)
            s = try box.decodeIfPresent(Int64.self, forKey: .s); d = try box.decodeIfPresent(Int64.self, forKey: .d)
            m = try box.decodeIfPresent(Int64.self, forKey: .m); a = try box.decodeIfPresent(Int64.self, forKey: .a)
            l = try box.decodeIfPresent(Int.self, forKey: .l); c = try box.decodeIfPresent(Int.self, forKey: .c); n = try box.decodeIfPresent(Int.self, forKey: .n)
            free = try box.decodeIfPresent(Int64.self, forKey: .free); family = try box.decodeIfPresent(UInt64.self, forKey: .family)
            files = try box.decodeIfPresent(Count.self, forKey: .files); folders = try box.decodeIfPresent(Int.self, forKey: .folders)
            skipped = try box.decodeIfPresent(Int.self, forKey: .skipped); cloud = try box.decodeIfPresent(Int.self, forKey: .cloud)
        }
        var file: FoundFile? {
            guard let p, let s else { return nil }
            return FoundFile(path: p, size: s, disk: d ?? s, modified: Date(timeIntervalSince1970: Double(m ?? 0)), opened: Date(timeIntervalSince1970: Double(a ?? 0)),
                             hardLinks: l ?? 1, inCloud: c == 1, frees: free, family: family)
        }
        var totals: ScanTotals {
            var t = ScanTotals()
            t.files = files?.number ?? 0; t.folders = folders ?? 0; t.disk = d ?? 0; t.skipped = skipped ?? 0; t.inCloud = cloud ?? 0
            return t
        }
    }

    static func event(_ text: String) -> DiskEvent? {
        guard let line = try? JSONDecoder().decode(Line.self, from: Data(text.utf8)) else { return nil }
        switch line.t {
        case "file": return line.file.map(DiskEvent.file)
        case "folder", "package": return line.p.map { .folder(FoundFolder(path: $0, disk: line.d ?? 0, files: line.n ?? 0, isPackage: line.t == "package")) }
        case "skip": return line.p.map { .skipped(path: $0, why: line.why ?? "unreadable") }
        case "stage": return .stage(line.name ?? "", files: line.files?.number ?? 0)
        case "progress": return .progress(line.totals)
        case "done": return .done(line.totals)
        case "copies":
            guard case .list(let files)? = line.files else { return nil }
            let found = files.compactMap(\.file)
            return found.count > 1 ? .copies(found) : nil
        default: return nil
        }
    }
}
