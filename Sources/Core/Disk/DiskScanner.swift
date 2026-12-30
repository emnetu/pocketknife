import Foundation

public struct FoundFile: Equatable, Hashable, Sendable, Identifiable {
    public let path: String
    public let size: Int64, disk: Int64
    public let modified: Date, opened: Date
    public let hardLinks: Int
    public let inCloud: Bool
    /// What macOS says would come back if this file alone went. Nil when it doesn't say.
    public var frees: Int64?
    /// APFS clones share a family, and share storage.
    public var family: UInt64?

    public var id: String { path }
    public var url: URL { URL(fileURLWithPath: path) }

    public init(path: String, size: Int64, disk: Int64, modified: Date, opened: Date, hardLinks: Int, inCloud: Bool, frees: Int64? = nil, family: UInt64? = nil) {
        self.path = path; self.size = size; self.disk = disk; self.modified = modified; self.opened = opened
        self.hardLinks = hardLinks; self.inCloud = inCloud; self.frees = frees; self.family = family
    }
}

public struct FoundFolder: Equatable, Sendable {
    public let path: String
    public let disk: Int64, files: Int
    public let isPackage: Bool
}

public struct ScanTotals: Equatable, Sendable {
    public var files = 0, folders = 0, disk: Int64 = 0, skipped = 0, inCloud = 0
    public init() {}
}

public enum DiskEvent: Equatable, Sendable {
    case file(FoundFile), folder(FoundFolder)
    case skipped(path: String, why: String)
    case stage(String, files: Int)
    case progress(ScanTotals)
    case copies([FoundFile])
    case done(ScanTotals)
}

public struct ScanOptions: Equatable, Sendable {
    /// Smaller files and folders are counted but not listed.
    public var smallestFile: Int64 = 1 << 20, smallestFolder: Int64 = 1 << 20
    public var exclude: [String] = []
    public var skipHidden = false
    public init() {}
}

/// Reads the disk and changes nothing: no iCloud downloads, no new "last opened" dates.
public protocol DiskScanner: Sendable {
    func scan(_ folders: [URL], _ options: ScanOptions) -> AsyncThrowingStream<DiskEvent, Error>
    /// Groups of files with exactly the same bytes, compared in full.
    func copies(in folders: [URL], _ options: ScanOptions) -> AsyncThrowingStream<DiskEvent, Error>
}

public enum Disk {
    /// The Blood helper when it's in the app, and the Swift scanner when it isn't.
    public static var scanner: DiskScanner { (try? Helper.url("pkscan")).map(BloodScanner.init) ?? SwiftScanner() }

    static let packages: Set<String> = ["app", "photoslibrary", "musiclibrary", "tvlibrary", "imovielibrary", "fcpbundle", "theater",
        "aplibrary", "migratedphotolibrary", "bundle", "framework", "plugin", "kext", "appex", "xpc", "logicx", "band", "pages", "numbers",
        "key", "rtfd", "xcarchive", "xcodeproj", "playground", "sparsebundle", "vmwarevm", "pvm"]
    static func isPackage(_ name: String) -> Bool { !name.hasPrefix(".") && packages.contains((name as NSString).pathExtension.lowercased()) }

    /// Asks APFS what removing this one file would give back, and which clones it shares storage with.
    static func storage(_ path: String) -> (frees: Int64, family: UInt64)? {
        var want = attrlist()
        want.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        want.forkattr = 0x8 | 0x100 // ATTR_CMNEXT_PRIVATESIZE, ATTR_CMNEXT_CLONEID
        var answer = [UInt8](repeating: 0, count: 64)
        // FSOPT_ATTR_CMN_EXTENDED and FSOPT_NOFOLLOW
        guard getattrlist(path, &want, &answer, answer.count, 0x21) == 0 else { return nil }
        return answer.withUnsafeBytes { raw in
            guard raw.loadUnaligned(as: UInt32.self) >= 20 else { return nil }
            return (raw.loadUnaligned(fromByteOffset: 4, as: Int64.self), raw.loadUnaligned(fromByteOffset: 12, as: UInt64.self))
        }
    }
}
