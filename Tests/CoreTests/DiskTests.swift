import Foundation
import Testing
@testable import Core

/// Real folders, but only ever ones made here.
private final class DiskFixture {
    let root: URL
    init() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("pk-disk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        root = URL(fileURLWithPath: String(cString: realpath(base.path, nil)))
    }
    deinit { try? FileManager.default.removeItem(at: root) }

    @discardableResult func write(_ path: String, seed: UInt8, bytes: Int = 100_000, age: Double = 0) throws -> URL {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((0..<bytes).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 8) ^ seed }).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000 - age)], ofItemAtPath: url.path)
        return url
    }
    var limits: Limits { Limits(allowed: [root]) }
    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path) }
}

private let scanners: [(String, DiskScanner)] = [
    ("swift", SwiftScanner()),
    ("blood", BloodScanner(program: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Vendor/blood/pkscan").standardizedFileURL)),
]

private func copies(_ scanner: DiskScanner, _ root: URL) async throws -> [[FoundFile]] {
    var options = ScanOptions(); options.smallestFile = 1
    var groups: [[FoundFile]] = []
    for try await event in scanner.copies(in: [root], options) { if case .copies(let files) = event { groups.append(files) } }
    return groups
}

@Suite struct DiskTests {
    @Test func bothScannersFindOnlyTrueCopies() async throws {
        let f = try DiskFixture()
        let a = try f.write("a.bin", seed: 1)
        try f.write("sub/b.bin", seed: 1)
        // Same size, same first and last 16 KB, one byte different in the middle.
        var near = try Data(contentsOf: a); near[50_000] ^= 1
        try near.write(to: f.root.appendingPathComponent("near.bin"))
        try f.write("other.bin", seed: 9)
        try FileManager.default.linkItem(at: a, to: f.root.appendingPathComponent("hard.bin"))
        try FileManager.default.createSymbolicLink(at: f.root.appendingPathComponent("link.bin"), withDestinationURL: a)
        try f.write("Thing.app/Contents/c.bin", seed: 1)
        for (name, scanner) in scanners {
            let groups = try await copies(scanner, f.root)
            #expect(groups.count == 1, "\(name)")
            #expect(groups.first?.count == 2, "\(name): hard links, symlinks and package contents aren't duplicates")
            #expect(groups.first?.contains { $0.path.hasSuffix("sub/b.bin") } == true, "\(name)")
        }
    }

    @Test func bothScannersAgreeOnSizes() async throws {
        let f = try DiskFixture()
        let a = try f.write("one/a.bin", seed: 1, bytes: 300_000)
        try f.write("two/deep/b.bin", seed: 2, bytes: 70_000)
        try f.write("Lib.photoslibrary/x/c.bin", seed: 3, bytes: 90_000)
        try FileManager.default.linkItem(at: a, to: f.root.appendingPathComponent("two/a-again.bin"))
        var results: [(totals: ScanTotals, files: Set<String>, folders: [String: Int64])] = []
        for (_, scanner) in scanners {
            var options = ScanOptions(); options.smallestFile = 1; options.smallestFolder = 1
            var files = Set<String>(), folders: [String: Int64] = [:], totals = ScanTotals()
            for try await event in scanner.scan([f.root], options) {
                switch event {
                case .file(let file): files.insert(file.path)
                case .folder(let folder): folders[folder.path] = folder.disk
                case .done(let t): totals = t
                default: break
                }
            }
            results.append((totals, files, folders))
        }
        #expect(results[0].files == results[1].files)
        #expect(!results[1].files.contains { $0.contains("photoslibrary") })
        #expect(results[0].totals.disk == results[1].totals.disk)
        #expect(results[0].totals.files == results[1].totals.files)
        #expect(results[0].folders[f.root.path] == results[1].folders[f.root.path])
        #expect(results[1].folders[f.root.path + "/Lib.photoslibrary"] != nil)
    }

    @Test func clonesAreKnownToFreeNothing() async throws {
        let f = try DiskFixture()
        let a = try f.write("a.bin", seed: 4, bytes: 2_000_000)
        try FileManager.default.copyItem(at: a, to: f.root.appendingPathComponent("clone.bin")) // APFS clones by default
        for (name, scanner) in scanners {
            let group = DuplicateGroup(try #require(try await copies(scanner, f.root).first))
            #expect(group.frees == 0, "\(name)")
            #expect(group.sharesStorage, "\(name)")
        }
    }

    @Test func scansLeaveLastOpenedAlone() async throws {
        let f = try DiskFixture()
        let old = timeval(tv_sec: 1_650_000_000, tv_usec: 0), modified = timeval(tv_sec: 1_640_000_000, tv_usec: 0)
        let files = [try f.write("a.bin", seed: 1), try f.write("b.bin", seed: 1)]
        for file in files { _ = [old, modified].withUnsafeBufferPointer { utimes(file.path, $0.baseAddress) } }
        for (name, scanner) in scanners {
            _ = try await copies(scanner, f.root)
            var info = stat(); lstat(files[1].path, &info)
            #expect(info.st_atimespec.tv_sec == old.tv_sec, "\(name)")
        }
    }

    @Test func limitsRefuseWhatIsntYours() throws {
        let f = try DiskFixture()
        #expect(f.limits.refusal(try f.write("Movies/film.mov", seed: 1).path) == nil)
        for path in ["Library/Mail/x", "Applications/y", ".ssh/id", "code/.git/config", "Movies/Lib.photoslibrary/originals/1.jpg", "Thing.app/Contents/Info.plist"] {
            #expect(f.limits.refusal(try f.write(path, seed: 1).path) != nil, "\(path)")
        }
        #expect(f.limits.refusal("/System/Library/CoreServices/SystemVersion.plist") != nil)
        #expect(Limits.standard.refusal("/etc/hosts") != nil)
        #expect(f.limits.refusal(f.root.appendingPathComponent("Movies").path) != nil)
        // A link inside the allowed folder that leads outside it.
        try FileManager.default.createSymbolicLink(at: f.root.appendingPathComponent("escape"), withDestinationURL: URL(fileURLWithPath: "/etc"))
        #expect(f.limits.refusal(f.root.path + "/escape/hosts") != nil)
        #expect(f.limits.refusal(f.root.path + "/Movies/../Library/Mail/x") != nil)
    }

    @Test func resolvingKeepsOneAndUndoBringsTheRestBack() async throws {
        let f = try DiskFixture()
        try f.write("Documents/Lease.pdf", seed: 5); try f.write("Downloads/Lease.pdf", seed: 5, age: 900); try f.write("Downloads/Lease copy.pdf", seed: 5)
        let group = DuplicateGroup(try #require(try await copies(scanners[1].1, f.root).first), home: f.root.path)
        #expect(group.keep.hasSuffix("Documents/Lease.pdf"))
        let remover = Remover(limits: f.limits)
        let removal = await remover.trash(group.extras, keeping: Dictionary(uniqueKeysWithValues: group.extras.map { ($0.path, group.keep) }))
        #expect(removal.moved.count == 2 && removal.refused.isEmpty)
        #expect(f.exists("Documents/Lease.pdf") && !f.exists("Downloads/Lease.pdf"))
        let back = remover.restore(removal)
        #expect(back.failed.isEmpty)
        #expect(f.exists("Downloads/Lease.pdf") && f.exists("Downloads/Lease copy.pdf"))
    }

    @Test func aChangedFileOrAMissingKeeperStopsTheMove() async throws {
        let f = try DiskFixture()
        for name in ["a.bin", "b.bin", "c.bin"] { try f.write(name, seed: 6) }
        let group = DuplicateGroup(try #require(try await copies(scanners[1].1, f.root).first), home: f.root.path)
        let keeping = Dictionary(uniqueKeysWithValues: group.extras.map { ($0.path, group.keep) })
        // Edited after review, then given its old date back: only the byte comparison can catch it.
        let edited = group.extras[0]
        var bytes = try Data(contentsOf: edited.url); bytes[70_000] ^= 1; try bytes.write(to: edited.url)
        try FileManager.default.setAttributes([.modificationDate: edited.modified], ofItemAtPath: edited.path)
        try FileManager.default.removeItem(atPath: group.keep)
        let removal = await Remover(limits: f.limits).trash(group.extras, keeping: keeping)
        #expect(removal.moved.isEmpty)
        #expect(removal.refused.count == 2)
        #expect(f.exists((edited.path as NSString).lastPathComponent))
    }

    @Test func emptyingTouchesOnlyWhatWasMoved() async throws {
        let f = try DiskFixture()
        let url = try f.write("old.bin", seed: 7, bytes: 500_000)
        var info = stat(); lstat(url.path, &info)
        let file = FoundFile(path: url.path, size: 500_000, disk: 500_000, modified: Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec)), opened: .now, hardLinks: 1, inCloud: false)
        let remover = Remover(limits: f.limits)
        let removal = await remover.trash([file])
        let place = try #require(removal.moved.first).inTrash
        // Someone else's file now has that name in the Trash.
        let aside = f.root.appendingPathComponent("aside.bin")
        try FileManager.default.moveItem(at: place, to: aside)
        try Data("theirs".utf8).write(to: place)
        #expect(remover.emptyFromTrash(removal) == (0, 1))
        #expect(try String(contentsOf: place, encoding: .utf8) == "theirs")
        try FileManager.default.removeItem(at: place) // the stand-in this test just wrote
        try FileManager.default.moveItem(at: aside, to: place)
        let done = remover.emptyFromTrash(removal)
        #expect(done.left == 0 && done.freed > 0)
        #expect(!FileManager.default.fileExists(atPath: place.path))
    }
}
