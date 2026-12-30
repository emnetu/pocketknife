import Foundation
import Registry

struct Zip: Engine {
    func run(_ work: Work) async throws -> [Made] {
        guard let first = work.inputs.first else { throw Problem("Choose something to zip first.") }
        let files = FileManager.default, folder = work.workspace.appendingPathComponent(UUID().uuidString, isDirectory: true), out = work.scratch("zip")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        // Copies on the same disk share their storage, so this is quick and takes no space.
        for input in work.inputs {
            try Task.checkCancellation()
            var place = folder.appendingPathComponent(input.lastPathComponent), n = 2
            while files.fileExists(atPath: place.path) { place = folder.appendingPathComponent(input.pathExtension.isEmpty ? "\(input.stem) \(n)" : "\(input.stem) \(n).\(input.pathExtension)"); n += 1 }
            do { try files.copyItem(at: input, to: place) } catch { throw Problem("“\(input.lastPathComponent)” couldn't be read.") }
        }
        work.progress(0.3)
        // Without the Mac-only extras, which show up as clutter on other computers.
        Self.tidy(folder)
        do { try await Helper.run(URL(fileURLWithPath: "/usr/bin/ditto"), ["-c", "-k", "--norsrc", "--noextattr", "--noqtn", "--noacl", folder.path, out.path]) }
        catch let failure as HelperFailed { throw Problem(failure.message.contains("No space") ? "There isn't enough space on the disk." : "The zip couldn't be made.") }
        return [Made(out, name: work.inputs.count == 1 ? first.stem : "Archive", from: first)]
    }
}

extension Zip {
    private static func tidy(_ folder: URL) {
        for case let url as URL in FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) ?? .init() where url.lastPathComponent == ".DS_Store" { try? FileManager.default.removeItem(at: url) }
    }
}

struct Unzip: Engine {
    func run(_ work: Work) async throws -> [Made] {
        var made: [Made] = []
        for (i, input) in work.inputs.enumerated() {
            try Task.checkCancellation()
            let name = input.lastPathComponent, folder = work.workspace.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var plain = input.stem
            if plain.lowercased().hasSuffix(".tar") { plain = String(plain.dropLast(4)) }
            do {
                // It refuses names that would land outside the folder. The locale is for names in other alphabets.
                try await Helper.run(URL(fileURLWithPath: "/usr/bin/bsdtar"), ["-x", "-f", input.path, "-C", folder.path, "--no-same-owner"], environment: ["LC_ALL": "en_US.UTF-8", "PATH": "/usr/bin:/bin"])
            } catch let failure as HelperFailed {
                let why = failure.message.lowercased()
                if why.contains("passphrase") || why.contains("encrypt") { throw Problem("“\(name)” is locked with a password, which this tool can't open yet.") }
                if why.contains("no space") { throw Problem("There isn't enough space on the disk.") }
                guard ["gz", "bz2", "xz"].contains(input.pathExtension.lowercased()), try await Self.single(input, to: folder.appendingPathComponent(plain)) else { throw Problem("“\(name)” can't be opened. It may be damaged or incomplete.") }
            }
            try? FileManager.default.removeItem(at: folder.appendingPathComponent("__MACOSX"))
            try Self.passOnWarning(from: input, to: folder)
            let inside = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.lastPathComponent != ".DS_Store" }
            guard !inside.isEmpty else { throw Problem("“\(name)” is empty.") }
            // One thing inside comes out as itself. Several get a folder.
            if inside.count == 1 { made.append(Made(inside[0], name: inside[0].pathExtension.isEmpty ? inside[0].lastPathComponent : inside[0].stem, from: input)) }
            else { made.append(Made(folder, name: plain, from: input)) }
            work.progress(Double(i + 1) / Double(work.inputs.count))
        }
        return made
    }

    /// A .gz with one plain file in it, not a tar.
    private static func single(_ input: URL, to out: URL) async throws -> Bool {
        let copy = out.deletingLastPathComponent().appendingPathComponent("packed.\(input.pathExtension.lowercased())")
        try FileManager.default.copyItem(at: input, to: copy)
        let program = ["gz": "/usr/bin/gunzip", "bz2": "/usr/bin/bunzip2"][input.pathExtension.lowercased()]
        guard let program else { try? FileManager.default.removeItem(at: copy); return false }
        do { try await Helper.run(URL(fileURLWithPath: program), ["-f", copy.path]) } catch is HelperFailed { try? FileManager.default.removeItem(at: copy); return false }
        try FileManager.default.moveItem(at: copy.deletingPathExtension(), to: out)
        return true
    }

    /// A download is marked so macOS checks apps from it before they open. What comes out keeps that mark.
    static func passOnWarning(from archive: URL, to folder: URL) throws {
        let key = "com.apple.quarantine", size = getxattr(archive.path, key, nil, 0, 0, 0)
        guard size > 0 else { return }
        var value = [UInt8](repeating: 0, count: size)
        guard getxattr(archive.path, key, &value, size, 0, 0) == size else { return }
        var failed = false
        for case let url as URL in FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) ?? .init() {
            if setxattr(url.path, key, value, size, 0, XATTR_NOFOLLOW) != 0, errno == EACCES {
                // Read-only files refuse it until they're writable for a moment.
                var info = stat(); lstat(url.path, &info)
                chmod(url.path, info.st_mode | S_IWUSR)
                if setxattr(url.path, key, value, size, 0, XATTR_NOFOLLOW) != 0 { failed = true }
                chmod(url.path, info.st_mode)
            }
        }
        if failed { throw Problem("macOS's safety mark couldn't be kept on every file, so nothing was unzipped.") }
    }
}
